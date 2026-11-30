-- PFML members-only backend. Run once in the Supabase dashboard:
-- SQL Editor > New query > paste this whole file > Run.
-- Safe to re-run: every statement is create-if-missing or replace.
--
-- What it sets up:
--   players          every Music League competitor (id + name), written by
--                    scripts/publish.py from the exports
--   members          which Google account is which player, one to one, and
--                    when they last opened their inbox
--   invites          one-time links that create that pairing
--   comment_votes    up/down votes on Music League vote comments
--   comment_reactions
--   comment_replies  replies to Music League vote comments
--   site_rounds, site_submissions, site_submission_owners
--                    rounds open for submissions on the site, the
--                    tracks, and (readable by nobody) who sent which
--   search_cache     the Submit page's YouTube search answers (no policies)
--   two private storage buckets: league-data (the site's JSON, readable by
--   members only) and league-exports (raw CSV backups, no client access)
--
-- Comments are identified by the id build.py already computes for every vote
-- comment: "<round id>|<spotify uri>|<voter id>". Nothing here copies the
-- comment text; it lives in the season JSON in league-data.
--
-- Access model: every table has row level security on. A signed-in Google
-- account that hasn't claimed an invite can see nothing but its own
-- membership row (which doesn't exist yet). The secret key used by
-- scripts/publish.py and scripts/invites.py bypasses these rules, so it must
-- never be put in the site.

-- ---------------------------------------------------------------- tables

create table if not exists public.players (
  competitor_id text primary key,
  name          text not null
);

create table if not exists public.members (
  user_id       uuid primary key references auth.users (id) on delete cascade,
  competitor_id text not null unique references public.players (competitor_id),
  role          text not null default 'member' check (role in ('member', 'admin')),
  created_at    timestamptz not null default now(),
  inbox_seen_at timestamptz                -- last time they opened the header inbox
);
-- For a project set up before inbox_seen_at existed (the create above
-- skips an existing table); supabase/migrations/2026-09-23_inbox_seen.sql
-- does the same for the live project.
alter table public.members add column if not exists inbox_seen_at timestamptz;

create table if not exists public.invites (
  code          text primary key,
  competitor_id text not null references public.players (competitor_id),
  created_at    timestamptz not null default now(),
  claimed_by    uuid references auth.users (id) on delete set null,
  claimed_at    timestamptz
);

create table if not exists public.comment_votes (
  comment_id text not null,
  user_id    uuid not null default auth.uid() references auth.users (id) on delete cascade,
  value      smallint not null check (value in (-1, 1)),
  created_at timestamptz not null default now(),
  primary key (comment_id, user_id)
);

-- The original 6 quick reactions are stored by name ('fire', 'heart', ...);
-- anything picked from the round page's searchable emoji picker is stored
-- as the emoji character itself (site/emoji-data.js has ~1,900 of them),
-- so the bound below is a length limit, not a fixed list. A project set up
-- from this file gets that straight away; an existing one needs the
-- migration in supabase/migrations/ that widens this same constraint.
create table if not exists public.comment_reactions (
  comment_id text not null,
  user_id    uuid not null default auth.uid() references auth.users (id) on delete cascade,
  reaction   text not null check (char_length(reaction) between 1 and 32),
  created_at timestamptz not null default now(),
  primary key (comment_id, user_id, reaction)
);

create table if not exists public.comment_replies (
  id         bigint generated always as identity primary key,
  comment_id text not null,
  user_id    uuid not null default auth.uid() references auth.users (id) on delete cascade,
  body       text not null check (char_length(btrim(body)) between 1 and 2000),
  created_at timestamptz not null default now()
);

-- The site loads one round at a time with comment_id LIKE '<round id>|%'.
create index if not exists comment_votes_prefix     on public.comment_votes     (comment_id text_pattern_ops);
create index if not exists comment_reactions_prefix on public.comment_reactions (comment_id text_pattern_ops);
create index if not exists comment_replies_prefix   on public.comment_replies   (comment_id text_pattern_ops);

-- ---------------------------------------------------------------- helpers
-- security definer so they can read members regardless of the caller's
-- own row-level access; search_path pinned so they can't be hijacked.

create or replace function public.is_member()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.members where user_id = auth.uid());
$$;

create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.members where user_id = auth.uid() and role = 'admin');
$$;

-- Links the signed-in Google account to the invite's player. One use per
-- invite, one player per account, one account per player.
create or replace function public.claim_invite(invite_code text)
returns text language plpgsql security definer set search_path = public as $$
declare
  inv public.invites%rowtype;
  uid uuid := auth.uid();
  existing text;
begin
  if uid is null then
    raise exception 'Sign in first.';
  end if;

  select competitor_id into existing from public.members where user_id = uid;
  if found then
    return existing;               -- already linked; the invite is left alone
  end if;

  select * into inv from public.invites where code = invite_code for update;
  if not found then
    raise exception 'That invite link isn''t valid. Check you copied all of it.';
  end if;
  if inv.claimed_by is not null then
    raise exception 'That invite link has already been used.';
  end if;
  if exists (select 1 from public.members where competitor_id = inv.competitor_id) then
    raise exception 'That player is already linked to a different Google account.';
  end if;

  insert into public.members (user_id, competitor_id) values (uid, inv.competitor_id);
  update public.invites set claimed_by = uid, claimed_at = now() where code = invite_code;
  return inv.competitor_id;
end;
$$;

-- The inbox's "seen up to here" mark. members has no UPDATE policy (a
-- member mustn't change their own role or player), so this is the one way
-- in, and it only ever touches inbox_seen_at on the caller's own row.
create or replace function public.mark_inbox_seen()
returns timestamptz language sql security definer set search_path = public as $$
  update public.members set inbox_seen_at = now() where user_id = auth.uid() returning inbox_seen_at;
$$;

revoke all on function public.mark_inbox_seen() from public, anon;
grant execute on function public.mark_inbox_seen() to authenticated;
revoke all on function public.claim_invite(text) from public, anon;
grant execute on function public.claim_invite(text) to authenticated;
grant execute on function public.is_member() to authenticated;
grant execute on function public.is_admin() to authenticated;

-- ---------------------------------------------------------------- row level security

alter table public.players           enable row level security;
alter table public.members           enable row level security;
alter table public.invites           enable row level security;   -- no policies: secret key only
alter table public.comment_votes     enable row level security;
alter table public.comment_reactions enable row level security;
alter table public.comment_replies   enable row level security;

drop policy if exists "members read players" on public.players;
create policy "members read players" on public.players
  for select to authenticated using (public.is_member());

drop policy if exists "read own or all as member" on public.members;
create policy "read own or all as member" on public.members
  for select to authenticated using (user_id = auth.uid() or public.is_member());

-- votes
drop policy if exists "members read votes" on public.comment_votes;
create policy "members read votes" on public.comment_votes
  for select to authenticated using (public.is_member());
drop policy if exists "members vote as themselves" on public.comment_votes;
create policy "members vote as themselves" on public.comment_votes
  for insert to authenticated with check (public.is_member() and user_id = auth.uid());
drop policy if exists "members change own vote" on public.comment_votes;
create policy "members change own vote" on public.comment_votes
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid() and public.is_member());
drop policy if exists "members remove own vote" on public.comment_votes;
create policy "members remove own vote" on public.comment_votes
  for delete to authenticated using (user_id = auth.uid());

-- reactions
drop policy if exists "members read reactions" on public.comment_reactions;
create policy "members read reactions" on public.comment_reactions
  for select to authenticated using (public.is_member());
drop policy if exists "members react as themselves" on public.comment_reactions;
create policy "members react as themselves" on public.comment_reactions
  for insert to authenticated with check (public.is_member() and user_id = auth.uid());
drop policy if exists "members remove own reaction" on public.comment_reactions;
create policy "members remove own reaction" on public.comment_reactions
  for delete to authenticated using (user_id = auth.uid());

-- replies: members read all, write as themselves, delete their own; an
-- admin can delete anyone's (moderation). No editing, to keep it simple.
drop policy if exists "members read replies" on public.comment_replies;
create policy "members read replies" on public.comment_replies
  for select to authenticated using (public.is_member());
drop policy if exists "members reply as themselves" on public.comment_replies;
create policy "members reply as themselves" on public.comment_replies
  for insert to authenticated with check (public.is_member() and user_id = auth.uid());
drop policy if exists "delete own reply or any as admin" on public.comment_replies;
create policy "delete own reply or any as admin" on public.comment_replies
  for delete to authenticated using (user_id = auth.uid() or public.is_admin());

-- ---------------------------------------------------------------- submissions on the site
-- The league's real tracks for a round, submitted on pfml.fun; voting stays
-- in Music League. Anonymous even to the admin: a submission row holds no
-- user and no time, and site_submission_owners (who sent which) has no
-- policies at all. supabase/migrations/2026-10-18_site_submissions.sql adds
-- the same to the live project. README, Submissions on the site.

create table if not exists public.site_rounds (
  id         uuid primary key default gen_random_uuid(),
  season_key text not null check (season_key ~ '^season[0-9]+$'),
  name       text not null check (char_length(btrim(name)) between 1 and 120),
  prompt     text not null default '' check (char_length(prompt) <= 2000),
  closes_at  timestamptz not null,
  closed_at  timestamptz,                  -- set when the admin closes it early
  created_at timestamptz not null default now()
);

create table if not exists public.site_submissions (
  id       uuid primary key default gen_random_uuid(),
  round_id uuid not null references public.site_rounds (id) on delete cascade,
  tag      text not null check (tag ~ '^[A-HJ-NP-Z][2-9]$'),
  platform text not null check (platform in ('spotify', 'youtube', 'soundcloud')),
  track    text not null check (
    (platform = 'spotify'    and track ~ '^[A-Za-z0-9]{22}$') or
    (platform = 'youtube'    and track ~ '^[A-Za-z0-9_-]{11}$') or
    (platform = 'soundcloud' and track ~ '^[a-z0-9_-]{1,100}/[a-z0-9_-]{1,200}$')),
  unique (round_id, tag),
  unique (round_id, platform, track)
);

create table if not exists public.site_submission_owners (
  submission_id uuid primary key references public.site_submissions (id) on delete cascade,
  round_id      uuid not null references public.site_rounds (id) on delete cascade,
  user_id       uuid not null references auth.users (id) on delete cascade,
  unique (round_id, user_id)               -- one track per member per round
);

-- Takes a submission, or swaps the track on the caller's existing one (the
-- tag stays, so their Music League note stays right). The round row is
-- locked first, so two submissions at once can't draw the same tag.
create or replace function public.submit_track(p_round uuid, p_platform text, p_track text)
returns text language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  r public.site_rounds%rowtype;
  mine uuid;
  new_tag text;
begin
  if not public.is_member() then
    raise exception 'Only league members can submit.';
  end if;
  select * into r from public.site_rounds where id = p_round for update;
  if not found then
    raise exception 'That round doesn''t exist.';
  end if;
  if r.closed_at is not null or now() >= r.closes_at then
    raise exception 'Submissions for this round are closed.';
  end if;
  if not ((p_platform = 'spotify'    and p_track ~ '^[A-Za-z0-9]{22}$') or
          (p_platform = 'youtube'    and p_track ~ '^[A-Za-z0-9_-]{11}$') or
          (p_platform = 'soundcloud' and p_track ~ '^[a-z0-9_-]{1,100}/[a-z0-9_-]{1,200}$')) then
    raise exception 'That isn''t a Spotify, YouTube or SoundCloud track the site can use.';
  end if;

  select o.submission_id into mine from public.site_submission_owners o
   where o.round_id = p_round and o.user_id = uid;

  if exists (select 1 from public.site_submissions s
              where s.round_id = p_round and s.platform = p_platform and s.track = p_track
                and s.id is distinct from mine) then
    raise exception 'Someone has already submitted that track this round.';
  end if;

  if mine is not null then
    update public.site_submissions set platform = p_platform, track = p_track
     where id = mine returning tag into new_tag;
    return new_tag;
  end if;

  if (select count(*) from public.site_submissions where round_id = p_round) >= 150 then
    raise exception 'This round is full.';
  end if;
  loop
    new_tag := substr('ABCDEFGHJKLMNPQRSTUVWXYZ', 1 + floor(random() * 24)::int, 1)
            || (2 + floor(random() * 8)::int)::text;
    exit when not exists (select 1 from public.site_submissions
                           where round_id = p_round and tag = new_tag);
  end loop;
  insert into public.site_submissions (round_id, tag, platform, track)
  values (p_round, new_tag, p_platform, p_track) returning id into mine;
  insert into public.site_submission_owners (submission_id, round_id, user_id)
  values (mine, p_round, uid);
  return new_tag;
end;
$$;

-- The caller's own submission for a round, if any: the only way anyone
-- sees which track is theirs.
create or replace function public.my_submission(p_round uuid)
returns table (tag text, platform text, track text)
language sql stable security definer set search_path = public as $$
  select s.tag, s.platform, s.track
    from public.site_submissions s
    join public.site_submission_owners o on o.submission_id = s.id
   where o.round_id = p_round and o.user_id = auth.uid();
$$;

-- Takes the caller's own submission back, while the round is still open.
create or replace function public.withdraw_submission(p_round uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.site_rounds
              where id = p_round and (closed_at is not null or now() >= closes_at)) then
    raise exception 'Submissions for this round are closed.';
  end if;
  delete from public.site_submissions s
   using public.site_submission_owners o
   where o.submission_id = s.id and o.round_id = p_round and o.user_id = auth.uid();
end;
$$;

-- How many tracks are in, for anyone in the league: a number, never who.
create or replace function public.site_submission_count(p_round uuid)
returns integer language sql stable security definer set search_path = public as $$
  select case when public.is_member()
              then (select count(*)::int from public.site_submissions where round_id = p_round)
         end;
$$;

revoke all on function public.submit_track(uuid, text, text) from public, anon;
grant execute on function public.submit_track(uuid, text, text) to authenticated;
revoke all on function public.my_submission(uuid) from public, anon;
grant execute on function public.my_submission(uuid) to authenticated;
revoke all on function public.withdraw_submission(uuid) from public, anon;
grant execute on function public.withdraw_submission(uuid) to authenticated;
revoke all on function public.site_submission_count(uuid) from public, anon;
grant execute on function public.site_submission_count(uuid) to authenticated;

alter table public.site_rounds            enable row level security;
alter table public.site_submissions       enable row level security;
alter table public.site_submission_owners enable row level security;   -- no policies: secret key only

-- Rounds: every member reads them; only the admin opens, edits or closes one.
drop policy if exists "members read site rounds" on public.site_rounds;
create policy "members read site rounds" on public.site_rounds
  for select to authenticated using (public.is_member());
drop policy if exists "admin opens site rounds" on public.site_rounds;
create policy "admin opens site rounds" on public.site_rounds
  for insert to authenticated with check (public.is_admin());
drop policy if exists "admin edits site rounds" on public.site_rounds;
create policy "admin edits site rounds" on public.site_rounds
  for update to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists "admin deletes site rounds" on public.site_rounds;
create policy "admin deletes site rounds" on public.site_rounds
  for delete to authenticated using (public.is_admin());

-- Submissions: nobody, the admin included, reads any until the round has
-- closed; then every member reads them all. No insert, update or delete
-- policies: the functions above are the only way to write.
drop policy if exists "members read a closed round's submissions" on public.site_submissions;
create policy "members read a closed round's submissions" on public.site_submissions
  for select to authenticated using (
    public.is_member() and exists (
      select 1 from public.site_rounds r
       where r.id = round_id and (r.closed_at is not null or now() >= r.closes_at)));

-- Written by scripts/round_playlists.py once a round has closed (the
-- shuffled order, what each track is, its copy on the other service, the
-- playlists); supabase/migrations/2026-10-19_round_playlists.sql adds the
-- same to the live project.
alter table public.site_rounds add column if not exists spotify_playlist text
  check (spotify_playlist ~ '^[A-Za-z0-9]{22}$');
alter table public.site_rounds add column if not exists youtube_playlist text
  check (youtube_playlist ~ '^[A-Za-z0-9_-]{10,64}$');
alter table public.site_rounds add column if not exists playlists_built_at timestamptz;

alter table public.site_submissions add column if not exists position integer
  check (position between 1 and 150);
alter table public.site_submissions add column if not exists title text
  check (char_length(title) <= 300);
alter table public.site_submissions add column if not exists artist text
  check (char_length(artist) <= 300);
alter table public.site_submissions add column if not exists spotify_match text
  check (spotify_match ~ '^[A-Za-z0-9]{22}$');
alter table public.site_submissions add column if not exists youtube_match text
  check (youtube_match ~ '^[A-Za-z0-9_-]{11}$');

-- Repeats within an open round: each submission's fingerprint and the
-- functions that compare a pick against the round without showing it.
-- supabase/migrations/2026-10-23_round_repeats.sql adds the same to the
-- live project. README, Submissions on the site, Repeats in this round.
alter table public.site_submissions add column if not exists fp_song text
  check (char_length(fp_song) <= 300 and fp_song ~ '^[a-z0-9 ]*$');
alter table public.site_submissions add column if not exists fp_names text[]
  check (cardinality(fp_names) <= 12);
alter table public.site_submissions add column if not exists fp_text text
  check (char_length(fp_text) <= 600 and fp_text ~ '^[a-z0-9 ]*$');
alter table public.site_submissions add column if not exists fp_for text
  check (char_length(fp_for) <= 320);

-- whether the words of `needle` appear together, in order, in `hay`
create or replace function public.fp_has(hay text, needle text)
returns boolean language sql immutable set search_path = public as $$
  select coalesce(needle, '') <> '' and coalesce(hay, '') <> ''
     and position(' ' || needle || ' ' in ' ' || hay || ' ') > 0;
$$;

-- An artist's name found in free text on its own. A short one-word name
-- ("low", "yes") turns up in too many titles to count.
create or replace function public.fp_name_in(hay text, name text)
returns boolean language sql immutable set search_path = public as $$
  select (char_length(name) >= 4 or position(' ' in name) > 0) and public.fp_has(hay, name);
$$;

create or replace function public.fp_ok(p_song text, p_names text[], p_text text)
returns boolean language sql immutable set search_path = public as $$
  select char_length(coalesce(p_song, '')) <= 300 and coalesce(p_song, '') ~ '^[a-z0-9 ]*$'
     and char_length(coalesce(p_text, '')) <= 600 and coalesce(p_text, '') ~ '^[a-z0-9 ]*$'
     and coalesce(cardinality(p_names), 0) <= 12
     and not exists (select 1 from unnest(coalesce(p_names, '{}'::text[])) n
                      where n is null or char_length(n) > 120 or n !~ '^[a-z0-9 ]+$');
$$;

-- Saves the fingerprint for the caller's own submission, while the round is
-- open, and only if it's for the track they have in now.
create or replace function public.describe_submission(p_round uuid, p_platform text, p_track text,
                                                      p_song text, p_names text[], p_text text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_member() then
    raise exception 'Only league members can submit.';
  end if;
  if exists (select 1 from public.site_rounds
              where id = p_round and (closed_at is not null or now() >= closes_at)) then
    raise exception 'Submissions for this round are closed.';
  end if;
  if not public.fp_ok(p_song, p_names, p_text) then
    raise exception 'That description of the track can''t be used.';
  end if;
  update public.site_submissions s
     set fp_song = coalesce(p_song, ''), fp_names = coalesce(p_names, '{}'::text[]),
         fp_text = coalesce(p_text, ''), fp_for = s.platform || ':' || s.track
    from public.site_submission_owners o
   where o.submission_id = s.id and o.round_id = p_round and o.user_id = auth.uid()
     and s.platform = p_platform and s.track = p_track;
end;
$$;

-- Whether the caller's own track has its fingerprint (a pick sent before
-- this existed, or from an out-of-date page, doesn't yet).
create or replace function public.my_submission_described(p_round uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.site_submissions s
                   join public.site_submission_owners o on o.submission_id = s.id
                  where o.round_id = p_round and o.user_id = auth.uid()
                    and s.fp_for = s.platform || ':' || s.track);
$$;

-- The strongest kind of repeat between a pick (m_) and one submission (o_),
-- or null: track (the very same), version (same song, same artist), song
-- (same song, another artist), title (same title, but the artist isn't
-- known or it's a one-word title), artist. A title or an artist found in
-- the other's free text counts too. Pure, so it can be tried on its own.
create or replace function public.fp_kind(m_platform text, m_track text, m_song text, m_names text[], m_text text,
                                          o_platform text, o_track text, o_song text, o_names text[], o_text text)
returns text language sql immutable set search_path = public as $$
  select case
    when o_platform = m_platform and o_track = m_track then 'track'
    when (m_song <> '' and m_song = o_song and m_names && o_names)
      or (public.fp_has(m_text, o_song) and exists (select 1 from unnest(o_names) n where public.fp_has(m_text, n)))
      or (public.fp_has(o_text, m_song) and exists (select 1 from unnest(m_names) n where public.fp_has(o_text, n)))
      then 'version'
    when m_song <> '' and m_song = o_song and position(' ' in m_song) > 0
      and cardinality(m_names) > 0 and cardinality(o_names) > 0
      then 'song'
    when (m_song <> '' and m_song = o_song)
      or (position(' ' in o_song) > 0 and public.fp_has(m_text, o_song))
      or (position(' ' in m_song) > 0 and public.fp_has(o_text, m_song))
      then 'title'
    when m_names && o_names
      or exists (select 1 from unnest(o_names) n where public.fp_name_in(m_text, n))
      or exists (select 1 from unnest(m_names) n where public.fp_name_in(o_text, n))
      then 'artist'
  end;
$$;

-- Which kinds of repeat a pick would be in this round. Each other
-- submission counts once, as its strongest kind; one without a fingerprint
-- for its current track can only match as the very same track. The
-- caller's own submission is left out. Kinds only: never which, or whose.
create or replace function public.round_repeats(p_round uuid, p_platform text, p_track text,
                                                p_song text, p_names text[], p_text text)
returns text[] language plpgsql stable security definer set search_path = public as $$
declare
  found text[];
begin
  if not public.is_member() then
    raise exception 'Only league members can check a round.';
  end if;
  if not public.fp_ok(p_song, p_names, p_text) then
    raise exception 'That description of the track can''t be used.';
  end if;
  select coalesce(array_agg(distinct x.kind) filter (where x.kind is not null), '{}'::text[]) into found
    from (select public.fp_kind(p_platform, p_track, coalesce(p_song, ''), coalesce(p_names, '{}'::text[]), coalesce(p_text, ''),
                                s.platform, s.track,
                                case when d.described then s.fp_song else '' end,
                                case when d.described then s.fp_names else '{}'::text[] end,
                                case when d.described then s.fp_text else '' end) as kind
            from public.site_submissions s
            cross join lateral (select s.fp_for is not distinct from s.platform || ':' || s.track as described) d
           where s.round_id = p_round
             and not exists (select 1 from public.site_submission_owners o
                              where o.submission_id = s.id and o.user_id = auth.uid())) x;
  return found;
end;
$$;

revoke all on function public.fp_has(text, text) from public, anon;
revoke all on function public.fp_name_in(text, text) from public, anon;
revoke all on function public.fp_ok(text, text[], text) from public, anon;
revoke all on function public.fp_kind(text, text, text, text[], text, text, text, text, text[], text) from public, anon;
revoke all on function public.describe_submission(uuid, text, text, text, text[], text) from public, anon;
grant execute on function public.describe_submission(uuid, text, text, text, text[], text) to authenticated;
revoke all on function public.my_submission_described(uuid) from public, anon;
grant execute on function public.my_submission_described(uuid) to authenticated;
revoke all on function public.round_repeats(uuid, text, text, text, text[], text) from public, anon;
grant execute on function public.round_repeats(uuid, text, text, text, text[], text) to authenticated;

-- Who has submitted to a round: player ids only, never which track.
-- supabase/migrations/2026-10-23_round_submitters.sql adds the same to
-- the live project. README, Submissions on the site, Who's in.
create or replace function public.site_round_submitters(p_round uuid)
returns setof text language sql stable security definer set search_path = public as $$
  select m.competitor_id
    from public.site_submission_owners o
    join public.members m on m.user_id = o.user_id
   where o.round_id = p_round and public.is_member()
   order by m.competitor_id;
$$;

revoke all on function public.site_round_submitters(uuid) from public, anon;
grant execute on function public.site_round_submitters(uuid) to authenticated;

-- The admin's view of unused invite links: who has one and when it was
-- made, never the link. supabase/migrations/2026-10-24_admin_invite_status.sql
-- adds the same to the live project. README, Admin status.
create or replace function public.admin_invite_status()
returns table (competitor_id text, made_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then
    raise exception 'Only the admin can see invite status.';
  end if;
  return query
    select i.competitor_id, max(i.created_at)
      from public.invites i
     where i.claimed_by is null
     group by i.competitor_id
     order by i.competitor_id;
end;
$$;

revoke all on function public.admin_invite_status() from public, anon;
grant execute on function public.admin_invite_status() to authenticated;

-- Search answers kept by the search-tracks Edge Function (YouTube's, for a
-- week). Service, text and day only, never who searched; no policies.
-- supabase/migrations/2026-10-19_search_cache.sql adds it to the live project.
create table if not exists public.search_cache (
  service   text not null check (service in ('spotify', 'youtube')),
  query     text not null check (char_length(query) between 1 and 120),
  results   jsonb not null,
  cached_on date not null default current_date,
  primary key (service, query)
);

alter table public.search_cache enable row level security;   -- no policies: secret key only

-- ---------------------------------------------------------------- voting on the site
-- supabase/migrations/2026-10-25_site_voting.sql adds the same to the live
-- project. README, Voting on the site.

-- Which rounds vote here, when voting closes, and their rules. The default
-- rules are Season 3's, measured from the exports 2026-10-25: 19 points, at
-- most 5 on one track, every point spent; a submitter who doesn't vote
-- scores 0 (the user's call, 2026-10-25; Music League let them keep it).
alter table public.site_rounds add column if not exists votes_on_site boolean not null default false;
alter table public.site_rounds add column if not exists voting_closes_at timestamptz;
alter table public.site_rounds add column if not exists voting_closed_at timestamptz;   -- the admin closed it early
alter table public.site_rounds add column if not exists point_budget smallint not null default 19
  check (point_budget between 1 and 100);
alter table public.site_rounds add column if not exists max_per_track smallint not null default 5
  check (max_per_track between 1 and 100);
alter table public.site_rounds add column if not exists nonvoters_keep_points boolean not null default false;

alter table public.site_rounds drop constraint if exists site_rounds_voting_shape;
alter table public.site_rounds add constraint site_rounds_voting_shape check (
  max_per_track <= point_budget
  and votes_on_site = (voting_closes_at is not null)
  and (voting_closes_at is null or voting_closes_at > closes_at));

-- Site voting is chosen when a round is opened and never changes after; the
-- rules can change only while submissions are still open.
create or replace function public.site_rounds_voting_fixed()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.votes_on_site is distinct from old.votes_on_site then
    raise exception 'Voting on the site is chosen when a round is opened, and can''t be changed after.';
  end if;
  if (new.point_budget, new.max_per_track, new.nonvoters_keep_points)
       is distinct from (old.point_budget, old.max_per_track, old.nonvoters_keep_points)
     and (old.closed_at is not null or now() >= old.closes_at) then
    raise exception 'The voting rules can''t change once submissions have closed.';
  end if;
  return new;
end;
$$;

drop trigger if exists site_rounds_voting_fixed on public.site_rounds;
create trigger site_rounds_voting_fixed before update on public.site_rounds
  for each row execute function public.site_rounds_voting_fixed();

-- One row per track a voter gave points or a comment to. No policies: the
-- functions below are the only way in, and nobody reads anyone's votes
-- until voting has closed.
create table if not exists public.site_votes (
  round_id      uuid not null references public.site_rounds (id) on delete cascade,
  submission_id uuid not null references public.site_submissions (id) on delete cascade,
  user_id       uuid not null references auth.users (id) on delete cascade,
  points        smallint not null check (points between 0 and 100),
  comment       text not null default '' check (char_length(comment) <= 2000),
  cast_at       timestamptz not null default now(),
  primary key (submission_id, user_id),
  check (points > 0 or char_length(btrim(comment)) > 0)
);
create index if not exists site_votes_round on public.site_votes (round_id, user_id);

alter table public.site_votes enable row level security;
revoke all on table public.site_votes from anon, authenticated;

-- Where a round is: 'submitting', then 'voting' and 'finished' for a round
-- that votes here, or 'closed' for one that votes in Music League.
create or replace function public.site_round_phase(p_round uuid)
returns text language sql stable security definer set search_path = public as $$
  select case
    when r.closed_at is null and now() < r.closes_at then 'submitting'
    when not r.votes_on_site then 'closed'
    when r.voting_closed_at is null and now() < r.voting_closes_at then 'voting'
    else 'finished' end
    from public.site_rounds r where r.id = p_round;
$$;

-- What's wrong with a ballot, or null when it's fine: the points on each
-- track, and whether each is the voter's own. Pure, so
-- tests/test_live_voting.py runs it against the real database.
create or replace function public.ballot_problem(p_budget int, p_max int, p_points int[], p_own boolean[])
returns text language sql immutable set search_path = public as $$
  select case
    when coalesce(cardinality(p_points), 0) <> coalesce(cardinality(p_own), 0)
      then 'The ballot doesn''t add up. Reload the page and try again.'
    when exists (select 1 from unnest(p_points) p where p is null or p < 0)
      then 'Points can''t be negative.'
    when exists (select 1 from unnest(p_points) p where p > p_max)
      then format('At most %s points on one track.', p_max)
    when exists (select 1 from unnest(p_points, p_own) as t(p, own) where own and p > 0)
      then 'You can''t give points to your own track.'
    when coalesce((select sum(p) from unnest(p_points) p), 0) <> p_budget
      then format('Spend exactly %s points. This ballot has %s.', p_budget,
                  coalesce((select sum(p) from unnest(p_points) p), 0))
  end;
$$;

-- The caller's ballot, replacing any earlier one, while voting is open:
-- [{"submission": "<id>", "points": 3, "comment": "..."}]. Only someone
-- with a track in the round votes; a comment can go on any track, their own
-- included, with or without points.
create or replace function public.cast_ballot(p_round uuid, p_ballot jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  r public.site_rounds%rowtype;
  mine uuid;
  sids uuid[];
  pts int[];
  cmts text[];
  problem text;
begin
  if not public.is_member() then
    raise exception 'Only league members can vote.';
  end if;
  select * into r from public.site_rounds where id = p_round;
  if not found then
    raise exception 'That round doesn''t exist.';
  end if;
  if public.site_round_phase(p_round) <> 'voting' then
    raise exception 'Voting for this round isn''t open.';
  end if;
  select o.submission_id into mine from public.site_submission_owners o
   where o.round_id = p_round and o.user_id = uid;
  if mine is null then
    raise exception 'Only players with a track in this round can vote.';
  end if;
  if jsonb_typeof(p_ballot) is distinct from 'array' or jsonb_array_length(p_ballot) > 150 then
    raise exception 'The ballot doesn''t add up. Reload the page and try again.';
  end if;

  select coalesce(array_agg((e->>'submission')::uuid), '{}'),
         coalesce(array_agg((e->>'points')::int), '{}'),
         coalesce(array_agg(coalesce(btrim(e->>'comment'), '')), '{}')
    into sids, pts, cmts
    from jsonb_array_elements(p_ballot) e;

  if exists (select 1 from unnest(sids) s
              where s is null or not exists (select 1 from public.site_submissions x
                                              where x.id = s and x.round_id = p_round))
     or (select count(distinct s) from unnest(sids) s) <> cardinality(sids) then
    raise exception 'The ballot doesn''t add up. Reload the page and try again.';
  end if;
  if exists (select 1 from unnest(cmts) c where char_length(c) > 2000) then
    raise exception 'A comment can be at most 2000 characters.';
  end if;

  problem := public.ballot_problem(r.point_budget, r.max_per_track, pts,
                                   array(select s = mine from unnest(sids) s));
  if problem is not null then
    raise exception '%', problem;
  end if;

  delete from public.site_votes where round_id = p_round and user_id = uid;
  insert into public.site_votes (round_id, submission_id, user_id, points, comment)
  select p_round, t.sid, uid, t.p, t.c
    from unnest(sids, pts, cmts) as t(sid, p, c)
   where t.p > 0 or t.c <> '';
end;
$$;

-- The caller's own ballot, to change it while voting is open.
create or replace function public.my_ballot(p_round uuid)
returns table (submission_id uuid, points smallint, comment text)
language sql stable security definer set search_path = public as $$
  select v.submission_id, v.points, v.comment
    from public.site_votes v
   where v.round_id = p_round and v.user_id = auth.uid() and public.is_member();
$$;

-- Who has voted: player ids only, never how.
create or replace function public.site_round_voters(p_round uuid)
returns setof text language sql stable security definer set search_path = public as $$
  select distinct m.competitor_id
    from public.site_votes v
    join public.members m on m.user_id = v.user_id
   where v.round_id = p_round and public.is_member()
   order by m.competitor_id;
$$;

-- Once voting has closed, and only then: every track's submitter and
-- score. points is what counts; earned is what voters gave it, which a
-- submitter who didn't vote loses unless the round says otherwise.
create or replace function public.site_round_results(p_round uuid)
returns table (submission_id uuid, competitor_id text, points int, earned int, voted boolean)
language sql stable security definer set search_path = public as $$
  select s.id, m.competitor_id,
         case when exists (select 1 from public.site_votes v where v.round_id = p_round and v.user_id = o.user_id)
                   or r.nonvoters_keep_points
              then coalesce(t.total, 0) else 0 end,
         coalesce(t.total, 0),
         exists (select 1 from public.site_votes v where v.round_id = p_round and v.user_id = o.user_id)
    from public.site_submissions s
    join public.site_rounds r on r.id = s.round_id
    left join public.site_submission_owners o on o.submission_id = s.id
    left join public.members m on m.user_id = o.user_id
    left join (select v.submission_id, sum(v.points)::int as total
                 from public.site_votes v where v.round_id = p_round
                group by v.submission_id) t on t.submission_id = s.id
   where s.round_id = p_round and public.is_member()
     and public.site_round_phase(p_round) = 'finished';
$$;

-- Once voting has closed: every vote and comment, with who gave it.
create or replace function public.site_round_votes(p_round uuid)
returns table (submission_id uuid, voter_id text, points smallint, comment text)
language sql stable security definer set search_path = public as $$
  select v.submission_id, m.competitor_id, v.points, v.comment
    from public.site_votes v
    join public.members m on m.user_id = v.user_id
   where v.round_id = p_round and public.is_member()
     and public.site_round_phase(p_round) = 'finished'
   order by v.submission_id, v.points desc, m.competitor_id;
$$;

revoke all on function public.site_rounds_voting_fixed() from public, anon, authenticated;
revoke all on function public.ballot_problem(int, int, int[], boolean[]) from public, anon, authenticated;
revoke all on function public.site_round_phase(uuid) from public, anon;
grant execute on function public.site_round_phase(uuid) to authenticated;
revoke all on function public.cast_ballot(uuid, jsonb) from public, anon;
grant execute on function public.cast_ballot(uuid, jsonb) to authenticated;
revoke all on function public.my_ballot(uuid) from public, anon;
grant execute on function public.my_ballot(uuid) to authenticated;
revoke all on function public.site_round_voters(uuid) from public, anon;
grant execute on function public.site_round_voters(uuid) to authenticated;
revoke all on function public.site_round_results(uuid) from public, anon;
grant execute on function public.site_round_results(uuid) to authenticated;
revoke all on function public.site_round_votes(uuid) from public, anon;
grant execute on function public.site_round_votes(uuid) to authenticated;

-- ---------------------------------------------------------------- site rounds in the stats
-- supabase/migrations/2026-10-25_site_rounds_export.sql adds the same to the
-- live project. README, Site rounds in the stats.

create or replace function public.site_rounds_export()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'rounds', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', r.id, 'season_key', r.season_key, 'name', r.name, 'prompt', r.prompt,
        'created_at', r.created_at, 'voting_ended_at', coalesce(r.voting_closed_at, r.voting_closes_at),
        'spotify_playlist', r.spotify_playlist, 'point_budget', r.point_budget,
        'nonvoters_keep_points', r.nonvoters_keep_points,
        'submissions', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', s.id, 'tag', s.tag, 'platform', s.platform, 'track', s.track,
            'title', s.title, 'artist', s.artist, 'spotify_match', s.spotify_match,
            'position', s.position, 'submitter', m.competitor_id) order by s.tag)
            from public.site_submissions s
            left join public.site_submission_owners o on o.submission_id = s.id
            left join public.members m on m.user_id = o.user_id
           where s.round_id = r.id), '[]'::jsonb),
        'votes', coalesce((
          select jsonb_agg(jsonb_build_object(
            'submission', v.submission_id, 'voter', m.competitor_id, 'points', v.points,
            'comment', v.comment, 'cast_at', v.cast_at) order by v.submission_id, m.competitor_id)
            from public.site_votes v
            join public.members m on m.user_id = v.user_id
           where v.round_id = r.id), '[]'::jsonb)
      ) order by r.created_at)
        from public.site_rounds r
       where r.votes_on_site and public.site_round_phase(r.id) = 'finished'), '[]'::jsonb),
    'players', coalesce((select jsonb_object_agg(p.competitor_id, p.name) from public.players p), '{}'::jsonb));
$$;

revoke all on function public.site_rounds_export() from public, anon, authenticated;
grant execute on function public.site_rounds_export() to service_role;

-- ---------------------------------------------------------------- reminders
-- supabase/migrations/2026-10-25_reminders.sql adds the same to the live
-- project. README, Reminders.

-- One row per phone or browser a member turned notifications on in: what
-- the push service needs to reach it. The endpoint belongs to whoever
-- turned it on last on that device.
create table if not exists public.push_subscriptions (
  endpoint   text primary key check (endpoint ~ '^https://' and char_length(endpoint) <= 1000),
  user_id    uuid not null references auth.users (id) on delete cascade,
  p256dh     text not null check (p256dh ~ '^[A-Za-z0-9_-]{80,100}$'),
  auth       text not null check (auth ~ '^[A-Za-z0-9_-]{16,32}$'),
  created_at timestamptz not null default now()
);
create index if not exists push_subscriptions_user on public.push_subscriptions (user_id);
alter table public.push_subscriptions enable row level security;
revoke all on table public.push_subscriptions from anon, authenticated;

-- Each member's choices: email (for when it's switched on), and which kinds
-- of notification they want, all on unless turned off. No row means all on.
create table if not exists public.reminder_settings (
  user_id  uuid primary key references auth.users (id) on delete cascade,
  email_on boolean not null default true
);
alter table public.reminder_settings add column if not exists round_open boolean not null default true;
alter table public.reminder_settings add column if not exists playlist_ready boolean not null default true;
alter table public.reminder_settings add column if not exists replies boolean not null default true;
alter table public.reminder_settings add column if not exists reactions boolean not null default true;
alter table public.reminder_settings add column if not exists voting boolean not null default true;
alter table public.reminder_settings enable row level security;
revoke all on table public.reminder_settings from anon, authenticated;

-- Every reminder sent, so none goes twice: claimed before it's sent.
create table if not exists public.reminders_sent (
  round_id uuid not null references public.site_rounds (id) on delete cascade,
  kind     text not null check (kind in ('round_open', 'playlist_ready',
                                         'vote_halfway', 'vote_5h', 'vote_2h', 'vote_1h')),
  user_id  uuid not null references auth.users (id) on delete cascade,
  channel  text not null check (channel in ('push', 'email')),
  sent_at  timestamptz not null default now(),
  primary key (round_id, kind, user_id, channel)
);
alter table public.reminders_sent enable row level security;
revoke all on table public.reminders_sent from anon, authenticated;

-- How far each member's inbox notifications have got: replies and
-- reactions after this have yet to be told.
create table if not exists public.inbox_notified (
  user_id uuid primary key references auth.users (id) on delete cascade,
  through timestamptz not null
);
alter table public.inbox_notified enable row level security;
revoke all on table public.inbox_notified from anon, authenticated;

-- A member turns notifications on (or again) on this device.
create or replace function public.save_push_subscription(p_endpoint text, p_p256dh text, p_auth text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_member() then
    raise exception 'Only league members can turn on notifications.';
  end if;
  insert into public.push_subscriptions (endpoint, user_id, p256dh, auth)
  values (p_endpoint, auth.uid(), p_p256dh, p_auth)
  on conflict (endpoint) do update
     set user_id = excluded.user_id, p256dh = excluded.p256dh, auth = excluded.auth, created_at = now();
  if (select count(*) from public.push_subscriptions where user_id = auth.uid()) > 10 then
    raise exception 'That''s more devices than notifications can go to. Turn them off on one you don''t use.';
  end if;
end;
$$;

-- A member turns notifications off on this device.
create or replace function public.remove_push_subscription(p_endpoint text)
returns void language sql security definer set search_path = public as $$
  delete from public.push_subscriptions where endpoint = p_endpoint and user_id = auth.uid();
$$;

-- The caller's own devices, for "Send me a test": nobody else's.
create or replace function public.my_push_subscriptions()
returns table (endpoint text, p256dh text, auth text)
language sql stable security definer set search_path = public as $$
  select s.endpoint, s.p256dh, s.auth from public.push_subscriptions s
   where s.user_id = auth.uid() and public.is_member();
$$;

-- Email reminders on or off, for the caller (the switch isn't on the site
-- until email is).
create or replace function public.set_email_reminders(p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_member() then
    raise exception 'Only league members have reminders.';
  end if;
  insert into public.reminder_settings (user_id, email_on) values (auth.uid(), p_on)
  on conflict (user_id) do update set email_on = excluded.email_on;
end;
$$;

-- What's due now, claimed so no other run sends it: for the sender only
-- (send-reminders, with the secret key). p_channels is what the sender can
-- send ('push', and 'email' once it has an email key). Who gets what:
--   round_open      everyone, for a round opened in the last 6 hours (so one
--                   open before reminders existed isn't announced late)
--   playlist_ready  everyone, for playlists built in the last 12 hours
--   vote_*          a round voted on the site, during voting: only players
--                   with a track in it who haven't voted. Of halfway, 5, 2
--                   and 1 hour left, only the latest that's passed, and none
--                   from before voting opened, so a late run never sends a
--                   pile and a short window never says "5 hours" with 3 left.
create or replace function public.reminders_claim(p_channels text[])
returns table (round_id uuid, kind text, user_id uuid, channel text, round_name text,
               closes_at timestamptz, email text, subscriptions jsonb)
language sql security definer set search_path = public as $$
  with rounds as (
    select r.*, public.site_round_phase(r.id) as phase,
           coalesce(r.closed_at, r.closes_at) as voting_opened
      from public.site_rounds r),
  targets as (
    select r.id as round_id, 'round_open'::text as kind, m.user_id
      from rounds r cross join public.members m
     where r.phase = 'submitting' and r.created_at > now() - interval '6 hours'
    union all
    select r.id, 'playlist_ready', m.user_id
      from rounds r cross join public.members m
     where r.playlists_built_at is not null and r.playlists_built_at > now() - interval '12 hours'
    union all
    select r.id, k.kind, o.user_id
      from rounds r
      cross join lateral (
        select t.kind from (values
            ('vote_halfway', r.voting_opened + (r.voting_closes_at - r.voting_opened) / 2),
            ('vote_5h', r.voting_closes_at - interval '5 hours'),
            ('vote_2h', r.voting_closes_at - interval '2 hours'),
            ('vote_1h', r.voting_closes_at - interval '1 hour')) as t(kind, due)
         where t.due <= now() and t.due >= r.voting_opened
         order by t.due desc limit 1) k
      join public.site_submission_owners o on o.round_id = r.id
     where r.phase = 'voting'
       and not exists (select 1 from public.site_votes v where v.round_id = r.id and v.user_id = o.user_id)),
  -- only the kinds the member wants (all, unless they turned one off)
  chosen as (
    select t.* from targets t
     where coalesce((select case when t.kind = 'round_open' then rs.round_open
                                 when t.kind = 'playlist_ready' then rs.playlist_ready
                                 else rs.voting end
                       from public.reminder_settings rs where rs.user_id = t.user_id), true)),
  wanted as (
    select t.round_id, t.kind, t.user_id, 'push'::text as channel from chosen t
     where 'push' = any(p_channels)
       and exists (select 1 from public.push_subscriptions s where s.user_id = t.user_id)
    union all
    select t.round_id, t.kind, t.user_id, 'email' from chosen t
     where 'email' = any(p_channels)
       and coalesce((select rs.email_on from public.reminder_settings rs where rs.user_id = t.user_id), true)
       and exists (select 1 from auth.users u where u.id = t.user_id and u.email is not null)),
  claimed as (
    insert into public.reminders_sent (round_id, kind, user_id, channel)
    select w.round_id, w.kind, w.user_id, w.channel from wanted w
    on conflict do nothing
    returning reminders_sent.round_id, reminders_sent.kind, reminders_sent.user_id, reminders_sent.channel)
  select c.round_id, c.kind, c.user_id, c.channel, r.name,
         case when c.kind like 'vote%' then r.voting_closes_at else r.closes_at end,
         case when c.channel = 'email' then (select u.email from auth.users u where u.id = c.user_id) end,
         case when c.channel = 'push' then (
           select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth)), '[]'::jsonb)
             from public.push_subscriptions s where s.user_id = c.user_id) end
    from claimed c join public.site_rounds r on r.id = c.round_id;
$$;

-- A device the push service says is gone (404 or 410): the sender forgets it.
create or replace function public.forget_push_endpoint(p_endpoint text)
returns void language sql security definer set search_path = public as $$
  delete from public.push_subscriptions where endpoint = p_endpoint;
$$;

-- Email's unsubscribe link (later): turns email off for that member.
create or replace function public.email_reminders_off(p_user uuid)
returns void language sql security definer set search_path = public as $$
  insert into public.reminder_settings (user_id, email_on) values (p_user, false)
  on conflict (user_id) do update set email_on = false;
$$;

-- The caller's choices, for the bell's switches.
create or replace function public.my_notification_choices()
returns table (round_open boolean, playlist_ready boolean, replies boolean, reactions boolean, voting boolean)
language sql stable security definer set search_path = public as $$
  select coalesce(s.round_open, true), coalesce(s.playlist_ready, true), coalesce(s.replies, true),
         coalesce(s.reactions, true), coalesce(s.voting, true)
    from (select 1) one
    left join public.reminder_settings s on s.user_id = auth.uid()
   where public.is_member();
$$;

-- One of the caller's switches; only these five names, so the column name
-- in the update can only ever be one of them.
create or replace function public.set_notification_choice(p_kind text, p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_member() then
    raise exception 'Only league members have notifications.';
  end if;
  if p_kind is null or p_kind not in ('round_open', 'playlist_ready', 'replies', 'reactions', 'voting') or p_on is null then
    raise exception 'That isn''t a notification you can turn on or off.';
  end if;
  insert into public.reminder_settings (user_id) values (auth.uid()) on conflict (user_id) do nothing;
  execute format('update public.reminder_settings set %I = $1 where user_id = $2', p_kind) using p_on, auth.uid();
end;
$$;

-- New replies and reactions on members' own comments (what their inbox
-- shows: a comment id ends with the commenter's player id), for the sender
-- only: one summary per member with a device, push only. Counted from when
-- they first turned a device on and never from more than a day back, so
-- turning on doesn't bring a flood; their own replies and reactions don't
-- count; each kind only if they want it. Runs one at a time (the lock), and
-- moves everyone's mark to now, so nothing is told twice.
create or replace function public.inbox_claim()
returns table (user_id uuid, replies int, reactions int, last_kind text, last_actor text, last_text text,
               subscriptions jsonb)
language plpgsql security definer set search_path = public as $$
#variable_conflict use_column
declare
  cutoff timestamptz := now();
begin
  perform pg_advisory_xact_lock(hashtext('pfml.inbox_claim'));
  return query
  with eligible as (
    select m.user_id, m.competitor_id,
           greatest(coalesce(n.through, (select min(s.created_at) from public.push_subscriptions s where s.user_id = m.user_id)),
                    cutoff - interval '1 day') as since,
           coalesce(rs.replies, true) as want_replies,
           coalesce(rs.reactions, true) as want_reactions
      from public.members m
      left join public.inbox_notified n on n.user_id = m.user_id
      left join public.reminder_settings rs on rs.user_id = m.user_id
     where exists (select 1 from public.push_subscriptions s where s.user_id = m.user_id)),
  items as (
    select e.user_id, 'reply'::text as kind, r.user_id as actor, r.body as body, r.created_at
      from eligible e
      join public.comment_replies r on split_part(r.comment_id, '|', 3) = e.competitor_id
     where e.want_replies and r.user_id <> e.user_id and r.created_at > e.since and r.created_at <= cutoff
    union all
    select e.user_id, 'reaction', x.user_id, x.reaction, x.created_at
      from eligible e
      join public.comment_reactions x on split_part(x.comment_id, '|', 3) = e.competitor_id
     where e.want_reactions and x.user_id <> e.user_id and x.created_at > e.since and x.created_at <= cutoff),
  latest as (
    select distinct on (i.user_id) i.user_id, i.kind, i.actor, i.body
      from items i order by i.user_id, i.created_at desc)
  select i.user_id,
         (count(*) filter (where i.kind = 'reply'))::int,
         (count(*) filter (where i.kind = 'reaction'))::int,
         l.kind,
         coalesce((select p.name from public.members am join public.players p on p.competitor_id = am.competitor_id
                    where am.user_id = l.actor), 'A member'),
         left(l.body, 140),
         (select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth)), '[]'::jsonb)
            from public.push_subscriptions s where s.user_id = i.user_id)
    from items i join latest l on l.user_id = i.user_id
   group by i.user_id, l.kind, l.actor, l.body;

  insert into public.inbox_notified (user_id, through)
  select distinct s.user_id, cutoff from public.push_subscriptions s
  on conflict (user_id) do update set through = excluded.through;
end;
$$;

revoke all on function public.save_push_subscription(text, text, text) from public, anon;
grant execute on function public.save_push_subscription(text, text, text) to authenticated;
revoke all on function public.remove_push_subscription(text) from public, anon;
grant execute on function public.remove_push_subscription(text) to authenticated;
revoke all on function public.my_push_subscriptions() from public, anon;
grant execute on function public.my_push_subscriptions() to authenticated;
revoke all on function public.set_email_reminders(boolean) from public, anon;
grant execute on function public.set_email_reminders(boolean) to authenticated;
revoke all on function public.reminders_claim(text[]) from public, anon, authenticated;
grant execute on function public.reminders_claim(text[]) to service_role;
revoke all on function public.forget_push_endpoint(text) from public, anon, authenticated;
grant execute on function public.forget_push_endpoint(text) to service_role;
revoke all on function public.email_reminders_off(uuid) from public, anon, authenticated;
grant execute on function public.email_reminders_off(uuid) to service_role;
revoke all on function public.my_notification_choices() from public, anon;
grant execute on function public.my_notification_choices() to authenticated;
revoke all on function public.set_notification_choice(text, boolean) from public, anon;
grant execute on function public.set_notification_choice(text, boolean) to authenticated;
revoke all on function public.inbox_claim() from public, anon, authenticated;
grant execute on function public.inbox_claim() to service_role;

-- ---------------------------------------------------------------- commissioners
-- supabase/migrations/2026-10-25_commissioner.sql adds the same to the live
-- project. It replaces the admin's insert and update policies on
-- site_rounds (above) with the commissioners'. README, Commissioners.

alter table public.members drop constraint if exists members_role_check;
alter table public.members add constraint members_role_check check (role in ('member', 'commissioner', 'admin'));

-- The admin or a commissioner: who may open and edit site rounds.
create or replace function public.is_commissioner()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.members where user_id = auth.uid() and role in ('commissioner', 'admin'));
$$;

-- The admin makes a member a commissioner, or a member again. Never the
-- admin's own row, and only someone who has joined the site.
create or replace function public.set_commissioner(p_competitor text, p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
declare
  current_role_ text;
begin
  if not public.is_admin() then
    raise exception 'Only the admin can choose commissioners.';
  end if;
  if p_on is null then
    raise exception 'Say whether they''re a commissioner.';
  end if;
  select role into current_role_ from public.members where competitor_id = p_competitor;
  if current_role_ is null then
    raise exception 'That player hasn''t joined the site.';
  end if;
  if current_role_ = 'admin' then
    raise exception 'The admin is always a commissioner.';
  end if;
  update public.members set role = case when p_on then 'commissioner' else 'member' end
   where competitor_id = p_competitor;
end;
$$;

drop policy if exists "admin opens site rounds" on public.site_rounds;
drop policy if exists "commissioners open site rounds" on public.site_rounds;
create policy "commissioners open site rounds" on public.site_rounds
  for insert to authenticated with check (public.is_commissioner());
drop policy if exists "admin edits site rounds" on public.site_rounds;
drop policy if exists "commissioners edit site rounds" on public.site_rounds;
create policy "commissioners edit site rounds" on public.site_rounds
  for update to authenticated using (public.is_commissioner()) with check (public.is_commissioner());

-- What anyone signed in (the admin included) can't do to a round's times:
-- reopen submissions or voting once they've closed, move a deadline into
-- the past, or move a closed round to another season. Closing early takes
-- the database's clock, not the browser's. Scripts and the SQL Editor (not
-- the 'authenticated' role) are left alone, so a mistake can still be fixed
-- by hand.
create or replace function public.site_rounds_times_guard()
returns trigger language plpgsql set search_path = public as $$
declare
  subs_closed boolean;
  votes_closed boolean;
begin
  if current_user <> 'authenticated' then
    return new;
  end if;
  if tg_op = 'INSERT' then
    if new.closes_at <= now() then
      raise exception 'The closing time has to be in the future.';
    end if;
    new.closed_at := null;
    new.voting_closed_at := null;
    return new;
  end if;

  subs_closed := old.closed_at is not null or now() >= old.closes_at;
  if subs_closed and (new.closes_at is distinct from old.closes_at or new.closed_at is distinct from old.closed_at) then
    raise exception 'Submissions for this round have closed, so its deadline can''t change.';
  end if;
  if subs_closed and new.season_key is distinct from old.season_key then
    raise exception 'A round can''t move to another season once submissions have closed.';
  end if;
  if new.closes_at is distinct from old.closes_at and new.closes_at <= now() then
    raise exception 'The closing time has to be in the future.';
  end if;
  if new.closed_at is distinct from old.closed_at then
    new.closed_at := now();
  end if;

  votes_closed := old.voting_closed_at is not null or (old.voting_closes_at is not null and now() >= old.voting_closes_at);
  if votes_closed and (new.voting_closes_at is distinct from old.voting_closes_at
                       or new.voting_closed_at is distinct from old.voting_closed_at) then
    raise exception 'Voting for this round has closed, so its deadline can''t change.';
  end if;
  if new.voting_closes_at is distinct from old.voting_closes_at and new.voting_closes_at <= now() then
    raise exception 'The voting deadline has to be in the future.';
  end if;
  if new.voting_closed_at is distinct from old.voting_closed_at then
    if subs_closed is false then
      raise exception 'Voting can''t close before submissions do.';
    end if;
    new.voting_closed_at := now();
  end if;
  return new;
end;
$$;

drop trigger if exists site_rounds_times_guard on public.site_rounds;
create trigger site_rounds_times_guard before insert or update on public.site_rounds
  for each row execute function public.site_rounds_times_guard();

revoke all on function public.is_commissioner() from public, anon;
grant execute on function public.is_commissioner() to authenticated;
revoke all on function public.set_commissioner(text, boolean) from public, anon;
grant execute on function public.set_commissioner(text, boolean) to authenticated;

-- ---------------------------------------------------------------- seasons on the site
-- supabase/migrations/2026-10-25_seasons.sql adds the same to the live project.
-- It replaces site_round_phase, submit_track, cast_ballot, reminders_claim,
-- site_rounds_export and site_rounds_times_guard: their definitions above are
-- what the earlier migrations ran, and these, last, are the ones that stand.
-- README, Seasons on the site.

-- A season set up on the site, with the rules every one of its rounds gets.
-- The number starts at 4: Season 3 was the last played in Music League.
create table if not exists public.site_seasons (
  key           text primary key check (key ~ '^season[0-9]+$' and substring(key from 7)::int >= 4),
  name          text not null check (char_length(btrim(name)) between 1 and 60),
  description   text not null default '' check (char_length(description) <= 2000),
  point_budget  smallint not null default 19 check (point_budget between 1 and 100),
  max_per_track smallint not null default 5 check (max_per_track between 1 and 100),
  nonvoters_keep_points boolean not null default false,
  timing        text not null default 'steady' check (timing in ('steady', 'accelerated', 'speedy')),
  submit_days   smallint not null default 2 check (submit_days between 1 and 14),
  vote_days     smallint not null default 5 check (vote_days between 1 and 14),
  created_at    timestamptz not null default now(),
  check (max_per_track <= point_budget)
);

-- Who's playing a season set up on the site: only they submit, and
-- Accelerated and Speedy wait on them.
create table if not exists public.site_season_players (
  season_key    text not null references public.site_seasons (key) on delete cascade,
  competitor_id text not null references public.players (competitor_id),
  primary key (season_key, competitor_id)
);

alter table public.site_seasons        enable row level security;
alter table public.site_season_players enable row level security;
drop policy if exists "members read site seasons" on public.site_seasons;
create policy "members read site seasons" on public.site_seasons
  for select to authenticated using (public.is_member());
drop policy if exists "members read site season players" on public.site_season_players;
create policy "members read site season players" on public.site_season_players
  for select to authenticated using (public.is_member());
revoke all on table public.site_seasons from anon, authenticated;
revoke all on table public.site_season_players from anon, authenticated;
grant select on table public.site_seasons to authenticated;
grant select on table public.site_season_players to authenticated;

-- When a round opens for submissions. A round made before this opened when
-- it was made.
alter table public.site_rounds add column if not exists opens_at timestamptz;
update public.site_rounds set opens_at = least(created_at, closes_at - interval '1 minute') where opens_at is null;
alter table public.site_rounds alter column opens_at set default now();
alter table public.site_rounds alter column opens_at set not null;
alter table public.site_rounds drop constraint if exists site_rounds_opens_first;
alter table public.site_rounds add constraint site_rounds_opens_first check (opens_at < closes_at);
create index if not exists site_rounds_season_opens on public.site_rounds (season_key, opens_at);

-- Where a round is: 'upcoming' before it opens, then as before.
create or replace function public.site_round_phase(p_round uuid)
returns text language sql stable security definer set search_path = public as $$
  select case
    when now() < r.opens_at then 'upcoming'
    when r.closed_at is null and now() < r.closes_at then 'submitting'
    when not r.votes_on_site then 'closed'
    when r.voting_closed_at is null and now() < r.voting_closes_at then 'voting'
    else 'finished' end
    from public.site_rounds r where r.id = p_round;
$$;

-- A number of days later on the league's clock, so a deadline stays at the
-- same time of day in Eastern time across a daylight-saving change.
create or replace function public.site_add_days(p_at timestamptz, p_days int)
returns timestamptz language sql stable set search_path = public as $$
  select ((p_at at time zone 'America/New_York') + make_interval(days => p_days)) at time zone 'America/New_York';
$$;

-- Lays out a season's rounds that haven't opened, one after another in
-- their order: each opens when the round before it closes voting, takes the
-- season's days to submit, then its days to vote. Before any round has
-- opened, the first keeps its first-playlist time.
create or replace function public.site_season_reschedule(p_season text)
returns void language plpgsql security definer set search_path = public as $$
declare
  s public.site_seasons%rowtype;
  r record;
  prev_vote timestamptz;
  opens timestamptz;
  closes timestamptz;
begin
  select * into s from public.site_seasons where key = p_season;
  if not found then return; end if;
  select x.voting_closes_at into prev_vote from public.site_rounds x
   where x.season_key = p_season and x.opens_at <= now() order by x.opens_at desc limit 1;
  for r in select x.id, x.closes_at from public.site_rounds x
            where x.season_key = p_season and x.opens_at > now() order by x.opens_at, x.created_at, x.id loop
    if prev_vote is null then
      closes := r.closes_at;
      opens := greatest(now(), public.site_add_days(closes, -s.submit_days));
    else
      opens := greatest(now(), prev_vote);
      closes := public.site_add_days(opens, s.submit_days);
    end if;
    prev_vote := public.site_add_days(closes, s.vote_days);
    update public.site_rounds set opens_at = opens, closes_at = closes, voting_closes_at = prev_vote where id = r.id;
  end loop;
end;
$$;

-- Moves every round of a season that hasn't opened yet earlier by p_by
-- (Speedy: the time a finished phase saved).
create or replace function public.site_season_shift(p_season text, p_by interval)
returns void language sql security definer set search_path = public as $$
  update public.site_rounds
     set opens_at = greatest(now(), opens_at - p_by), closes_at = closes_at - p_by, voting_closes_at = voting_closes_at - p_by
   where season_key = p_season and opens_at > now();
$$;

-- Accelerated and Speedy: once everyone playing who has joined the site has
-- a track in, submissions close; once everyone with a track has voted,
-- voting closes. Speedy also moves the rest of the season up by the time
-- saved. Steady waits for the deadlines.
create or replace function public.site_round_finish_early(p_round uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  r public.site_rounds%rowtype;
  s public.site_seasons%rowtype;
  saved interval;
begin
  select * into r from public.site_rounds where id = p_round for update;
  select * into s from public.site_seasons where key = r.season_key;
  if not found or s.timing = 'steady' then return; end if;
  if public.site_round_phase(p_round) = 'submitting' then
    if not exists (select 1 from public.site_season_players p join public.members m on m.competitor_id = p.competitor_id
                    where p.season_key = s.key)
       or exists (select 1 from public.site_season_players p join public.members m on m.competitor_id = p.competitor_id
                   where p.season_key = s.key
                     and not exists (select 1 from public.site_submission_owners o where o.round_id = p_round and o.user_id = m.user_id)) then
      return;
    end if;
    saved := r.closes_at - now();
    update public.site_rounds set closed_at = now() where id = p_round;
    if s.timing = 'speedy' then
      -- voting keeps its full length, so its deadline must not fall before
      -- the old submission deadline: that deadline becomes now too
      update public.site_rounds set closes_at = now(), voting_closes_at = voting_closes_at - saved where id = p_round;
      perform public.site_season_shift(s.key, saved);
    end if;
  elsif public.site_round_phase(p_round) = 'voting' then
    if exists (select 1 from public.site_submission_owners o
                where o.round_id = p_round
                  and not exists (select 1 from public.site_votes v where v.round_id = p_round and v.user_id = o.user_id)) then
      return;
    end if;
    saved := r.voting_closes_at - now();
    update public.site_rounds set voting_closed_at = now() where id = p_round;
    if s.timing = 'speedy' then
      perform public.site_season_shift(s.key, saved);
    end if;
  end if;
end;
$$;

-- Takes a submission, as before, and now: not before the round opens, only
-- from someone playing when the season was set up on the site, and, when
-- it's the last track in, closes submissions early (Accelerated, Speedy).
create or replace function public.submit_track(p_round uuid, p_platform text, p_track text)
returns text language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  r public.site_rounds%rowtype;
  mine uuid;
  new_tag text;
begin
  if not public.is_member() then
    raise exception 'Only league members can submit.';
  end if;
  select * into r from public.site_rounds where id = p_round for update;
  if not found then
    raise exception 'That round doesn''t exist.';
  end if;
  if now() < r.opens_at then
    raise exception 'This round hasn''t opened yet.';
  end if;
  if r.closed_at is not null or now() >= r.closes_at then
    raise exception 'Submissions for this round are closed.';
  end if;
  if exists (select 1 from public.site_seasons s where s.key = r.season_key)
     and not exists (select 1 from public.site_season_players p join public.members m on m.competitor_id = p.competitor_id
                      where p.season_key = r.season_key and m.user_id = uid) then
    raise exception 'You aren''t playing this season. Ask a commissioner to add you.';
  end if;
  if not ((p_platform = 'spotify'    and p_track ~ '^[A-Za-z0-9]{22}$') or
          (p_platform = 'youtube'    and p_track ~ '^[A-Za-z0-9_-]{11}$') or
          (p_platform = 'soundcloud' and p_track ~ '^[a-z0-9_-]{1,100}/[a-z0-9_-]{1,200}$')) then
    raise exception 'That isn''t a Spotify, YouTube or SoundCloud track the site can use.';
  end if;

  select o.submission_id into mine from public.site_submission_owners o
   where o.round_id = p_round and o.user_id = uid;

  if exists (select 1 from public.site_submissions s
              where s.round_id = p_round and s.platform = p_platform and s.track = p_track
                and s.id is distinct from mine) then
    raise exception 'Someone has already submitted that track this round.';
  end if;

  if mine is not null then
    update public.site_submissions set platform = p_platform, track = p_track
     where id = mine returning tag into new_tag;
    return new_tag;
  end if;

  if (select count(*) from public.site_submissions where round_id = p_round) >= 150 then
    raise exception 'This round is full.';
  end if;
  loop
    new_tag := substr('ABCDEFGHJKLMNPQRSTUVWXYZ', 1 + floor(random() * 24)::int, 1)
            || (2 + floor(random() * 8)::int)::text;
    exit when not exists (select 1 from public.site_submissions
                           where round_id = p_round and tag = new_tag);
  end loop;
  insert into public.site_submissions (round_id, tag, platform, track)
  values (p_round, new_tag, p_platform, p_track) returning id into mine;
  insert into public.site_submission_owners (submission_id, round_id, user_id)
  values (mine, p_round, uid);
  perform public.site_round_finish_early(p_round);
  return new_tag;
end;
$$;

-- The caller's ballot, as before, and now, when it's the last one in,
-- closes voting early (Accelerated, Speedy).
create or replace function public.cast_ballot(p_round uuid, p_ballot jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  r public.site_rounds%rowtype;
  mine uuid;
  sids uuid[];
  pts int[];
  cmts text[];
  problem text;
begin
  if not public.is_member() then
    raise exception 'Only league members can vote.';
  end if;
  select * into r from public.site_rounds where id = p_round;
  if not found then
    raise exception 'That round doesn''t exist.';
  end if;
  if public.site_round_phase(p_round) <> 'voting' then
    raise exception 'Voting for this round isn''t open.';
  end if;
  select o.submission_id into mine from public.site_submission_owners o
   where o.round_id = p_round and o.user_id = uid;
  if mine is null then
    raise exception 'Only players with a track in this round can vote.';
  end if;
  if jsonb_typeof(p_ballot) is distinct from 'array' or jsonb_array_length(p_ballot) > 150 then
    raise exception 'The ballot doesn''t add up. Reload the page and try again.';
  end if;

  select coalesce(array_agg((e->>'submission')::uuid), '{}'),
         coalesce(array_agg((e->>'points')::int), '{}'),
         coalesce(array_agg(coalesce(btrim(e->>'comment'), '')), '{}')
    into sids, pts, cmts
    from jsonb_array_elements(p_ballot) e;

  if exists (select 1 from unnest(sids) s
              where s is null or not exists (select 1 from public.site_submissions x
                                              where x.id = s and x.round_id = p_round))
     or (select count(distinct s) from unnest(sids) s) <> cardinality(sids) then
    raise exception 'The ballot doesn''t add up. Reload the page and try again.';
  end if;
  if exists (select 1 from unnest(cmts) c where char_length(c) > 2000) then
    raise exception 'A comment can be at most 2000 characters.';
  end if;

  problem := public.ballot_problem(r.point_budget, r.max_per_track, pts,
                                   array(select s = mine from unnest(sids) s));
  if problem is not null then
    raise exception '%', problem;
  end if;

  delete from public.site_votes where round_id = p_round and user_id = uid;
  insert into public.site_votes (round_id, submission_id, user_id, points, comment)
  select p_round, t.sid, uid, t.p, t.c
    from unnest(sids, pts, cmts) as t(sid, p, c)
   where t.p > 0 or t.c <> '';
  perform public.site_round_finish_early(p_round);
end;
$$;

-- The reminder finder, as before, and now: a round is announced when it
-- opens (not when it was made), and a round in a season set up on the site
-- only to the people playing it.
create or replace function public.reminders_claim(p_channels text[])
returns table (round_id uuid, kind text, user_id uuid, channel text, round_name text,
               closes_at timestamptz, email text, subscriptions jsonb)
language sql security definer set search_path = public as $$
  with rounds as (
    select r.*, public.site_round_phase(r.id) as phase,
           coalesce(r.closed_at, r.closes_at) as voting_opened
      from public.site_rounds r),
  targets as (
    select r.id as round_id, 'round_open'::text as kind, m.user_id
      from rounds r cross join public.members m
     where r.phase = 'submitting' and r.opens_at > now() - interval '6 hours'
       and (not exists (select 1 from public.site_seasons s where s.key = r.season_key)
            or exists (select 1 from public.site_season_players p
                        where p.season_key = r.season_key and p.competitor_id = m.competitor_id))
    union all
    select r.id, 'playlist_ready', m.user_id
      from rounds r cross join public.members m
     where r.playlists_built_at is not null and r.playlists_built_at > now() - interval '12 hours'
    union all
    select r.id, k.kind, o.user_id
      from rounds r
      cross join lateral (
        select t.kind from (values
            ('vote_halfway', r.voting_opened + (r.voting_closes_at - r.voting_opened) / 2),
            ('vote_5h', r.voting_closes_at - interval '5 hours'),
            ('vote_2h', r.voting_closes_at - interval '2 hours'),
            ('vote_1h', r.voting_closes_at - interval '1 hour')) as t(kind, due)
         where t.due <= now() and t.due >= r.voting_opened
         order by t.due desc limit 1) k
      join public.site_submission_owners o on o.round_id = r.id
     where r.phase = 'voting'
       and not exists (select 1 from public.site_votes v where v.round_id = r.id and v.user_id = o.user_id)),
  -- only the kinds the member wants (all, unless they turned one off)
  chosen as (
    select t.* from targets t
     where coalesce((select case when t.kind = 'round_open' then rs.round_open
                                 when t.kind = 'playlist_ready' then rs.playlist_ready
                                 else rs.voting end
                       from public.reminder_settings rs where rs.user_id = t.user_id), true)),
  wanted as (
    select t.round_id, t.kind, t.user_id, 'push'::text as channel from chosen t
     where 'push' = any(p_channels)
       and exists (select 1 from public.push_subscriptions s where s.user_id = t.user_id)
    union all
    select t.round_id, t.kind, t.user_id, 'email' from chosen t
     where 'email' = any(p_channels)
       and coalesce((select rs.email_on from public.reminder_settings rs where rs.user_id = t.user_id), true)
       and exists (select 1 from auth.users u where u.id = t.user_id and u.email is not null)),
  claimed as (
    insert into public.reminders_sent (round_id, kind, user_id, channel)
    select w.round_id, w.kind, w.user_id, w.channel from wanted w
    on conflict do nothing
    returning reminders_sent.round_id, reminders_sent.kind, reminders_sent.user_id, reminders_sent.channel)
  select c.round_id, c.kind, c.user_id, c.channel, r.name,
         case when c.kind like 'vote%' then r.voting_closes_at else r.closes_at end,
         case when c.channel = 'email' then (select u.email from auth.users u where u.id = c.user_id) end,
         case when c.channel = 'push' then (
           select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth)), '[]'::jsonb)
             from public.push_subscriptions s where s.user_id = c.user_id) end
    from claimed c join public.site_rounds r on r.id = c.round_id;
$$;

-- Finished rounds voted here, for publish.py, as before, and now: each
-- round dated by when it opened (a season's rounds are all made at once),
-- in that order, and the names of the seasons set up on the site.
create or replace function public.site_rounds_export()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'rounds', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', r.id, 'season_key', r.season_key, 'name', r.name, 'prompt', r.prompt,
        'created_at', r.opens_at, 'voting_ended_at', coalesce(r.voting_closed_at, r.voting_closes_at),
        'spotify_playlist', r.spotify_playlist, 'point_budget', r.point_budget,
        'nonvoters_keep_points', r.nonvoters_keep_points,
        'submissions', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', s.id, 'tag', s.tag, 'platform', s.platform, 'track', s.track,
            'title', s.title, 'artist', s.artist, 'spotify_match', s.spotify_match,
            'position', s.position, 'submitter', m.competitor_id) order by s.tag)
            from public.site_submissions s
            left join public.site_submission_owners o on o.submission_id = s.id
            left join public.members m on m.user_id = o.user_id
           where s.round_id = r.id), '[]'::jsonb),
        'votes', coalesce((
          select jsonb_agg(jsonb_build_object(
            'submission', v.submission_id, 'voter', m.competitor_id, 'points', v.points,
            'comment', v.comment, 'cast_at', v.cast_at) order by v.submission_id, m.competitor_id)
            from public.site_votes v
            join public.members m on m.user_id = v.user_id
           where v.round_id = r.id), '[]'::jsonb)
      ) order by r.opens_at, r.created_at)
        from public.site_rounds r
       where r.votes_on_site and public.site_round_phase(r.id) = 'finished'), '[]'::jsonb),
    'players', coalesce((select jsonb_object_agg(p.competitor_id, p.name) from public.players p), '{}'::jsonb),
    'seasons', coalesce((select jsonb_object_agg(s.key, s.name) from public.site_seasons s), '{}'::jsonb));
$$;

-- The deadline guard, as before, and now: a round's opening time can't
-- change once it has opened, or move into the past; a round can't be added
-- to, or moved into or out of, a season set up on the site except through
-- the functions below; and a round made by hand opens when it's made and
-- votes in Music League.
create or replace function public.site_rounds_times_guard()
returns trigger language plpgsql set search_path = public as $$
declare
  started boolean;
  subs_closed boolean;
  votes_closed boolean;
begin
  if current_user <> 'authenticated' then
    return new;
  end if;
  if tg_op = 'INSERT' then
    if exists (select 1 from public.site_seasons s where s.key = new.season_key) then
      raise exception 'Add a round to this season from its section on the Commissioner page.';
    end if;
    if new.votes_on_site then
      raise exception 'Only a season set up on the site votes on the site.';
    end if;
    if new.closes_at <= now() then
      raise exception 'The closing time has to be in the future.';
    end if;
    new.opens_at := now();
    new.closed_at := null;
    new.voting_closed_at := null;
    return new;
  end if;

  started := now() >= old.opens_at;
  if new.opens_at is distinct from old.opens_at then
    if started then
      raise exception 'This round has opened, so its opening time can''t change.';
    end if;
    if new.opens_at <= now() then
      raise exception 'The opening time has to be in the future.';
    end if;
  end if;
  if new.season_key is distinct from old.season_key
     and exists (select 1 from public.site_seasons s where s.key in (old.season_key, new.season_key)) then
    raise exception 'A round can''t move into or out of a season set up on the site.';
  end if;

  subs_closed := old.closed_at is not null or now() >= old.closes_at;
  if subs_closed and (new.closes_at is distinct from old.closes_at or new.closed_at is distinct from old.closed_at) then
    raise exception 'Submissions for this round have closed, so its deadline can''t change.';
  end if;
  if subs_closed and new.season_key is distinct from old.season_key then
    raise exception 'A round can''t move to another season once submissions have closed.';
  end if;
  if new.closes_at is distinct from old.closes_at and new.closes_at <= now() then
    raise exception 'The closing time has to be in the future.';
  end if;
  if new.closed_at is distinct from old.closed_at then
    if not started then
      raise exception 'This round hasn''t opened yet.';
    end if;
    new.closed_at := now();
  end if;

  votes_closed := old.voting_closed_at is not null or (old.voting_closes_at is not null and now() >= old.voting_closes_at);
  if votes_closed and (new.voting_closes_at is distinct from old.voting_closes_at
                       or new.voting_closed_at is distinct from old.voting_closed_at) then
    raise exception 'Voting for this round has closed, so its deadline can''t change.';
  end if;
  if new.voting_closes_at is distinct from old.voting_closes_at and new.voting_closes_at <= now() then
    raise exception 'The voting deadline has to be in the future.';
  end if;
  if new.voting_closed_at is distinct from old.voting_closed_at then
    if subs_closed is false then
      raise exception 'Voting can''t close before submissions do.';
    end if;
    new.voting_closed_at := now();
  end if;
  return new;
end;
$$;

-- ---------------------------------------------------------------- what commissioners call

-- Sets up a season: its rules, who's playing, and its rounds, laid out one
-- after another from the first playlist (when round 1's submissions close).
-- p: {key, name, description, point_budget, max_per_track,
-- nonvoters_keep_points, timing, submit_days, vote_days, first_playlist_at,
-- rounds: [{name, prompt}], players: [competitor id]}.
create or replace function public.create_site_season(p jsonb)
returns text language plpgsql security definer set search_path = public as $$
declare
  k text := p->>'key';
  s public.site_seasons%rowtype;
  first_close timestamptz;
  item jsonb;
  opens timestamptz;
  closes timestamptz;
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
  if jsonb_typeof(p->'players') is distinct from 'array' or jsonb_array_length(p->'players') < 2 then
    raise exception 'A season needs at least 2 players.';
  end if;
  if btrim(coalesce(p->>'name', '')) = '' then
    raise exception 'Give the season a name.';
  end if;
  if exists (select 1 from jsonb_array_elements(p->'rounds') e where btrim(coalesce(e->>'name', '')) = '') then
    raise exception 'Every round needs a name.';
  end if;
  first_close := (p->>'first_playlist_at')::timestamptz;
  if first_close is null or first_close <= now() then
    raise exception 'The first playlist has to be in the future.';
  end if;

  insert into public.site_seasons (key, name, description, point_budget, max_per_track, nonvoters_keep_points,
                                   timing, submit_days, vote_days)
  values (k, btrim(coalesce(p->>'name', '')), btrim(coalesce(p->>'description', '')),
          coalesce((p->>'point_budget')::smallint, 19), coalesce((p->>'max_per_track')::smallint, 5),
          coalesce((p->>'nonvoters_keep_points')::boolean, false), coalesce(p->>'timing', 'steady'),
          coalesce((p->>'submit_days')::smallint, 2), coalesce((p->>'vote_days')::smallint, 5))
  returning * into s;
  insert into public.site_season_players (season_key, competitor_id)
  select distinct k, x from jsonb_array_elements_text(p->'players') x;

  for item in select e from jsonb_array_elements(p->'rounds') e loop
    n := n + 1;
    if n = 1 then
      closes := first_close;
      opens := greatest(now(), public.site_add_days(closes, -s.submit_days));
    else
      opens := public.site_add_days(closes, s.vote_days);
      closes := public.site_add_days(opens, s.submit_days);
    end if;
    insert into public.site_rounds (season_key, name, prompt, opens_at, closes_at, votes_on_site, voting_closes_at,
                                    point_budget, max_per_track, nonvoters_keep_points)
    values (k, btrim(coalesce(item->>'name', '')), btrim(coalesce(item->>'prompt', '')), opens, closes, true,
            public.site_add_days(closes, s.vote_days), s.point_budget, s.max_per_track, s.nonvoters_keep_points);
  end loop;
  return k;
end;
$$;

-- Changes a season's details, rules or timing. Rules reach every round
-- whose submissions haven't closed; days and order reach the rounds that
-- haven't opened, which are laid out again.
create or replace function public.update_site_season(p_key text, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  s public.site_seasons%rowtype;
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can change a season.';
  end if;
  update public.site_seasons set
    name = btrim(coalesce(p->>'name', name)),
    description = btrim(coalesce(p->>'description', description)),
    point_budget = coalesce((p->>'point_budget')::smallint, point_budget),
    max_per_track = coalesce((p->>'max_per_track')::smallint, max_per_track),
    nonvoters_keep_points = coalesce((p->>'nonvoters_keep_points')::boolean, nonvoters_keep_points),
    timing = coalesce(p->>'timing', timing),
    submit_days = coalesce((p->>'submit_days')::smallint, submit_days),
    vote_days = coalesce((p->>'vote_days')::smallint, vote_days)
   where key = p_key
  returning * into s;
  if not found then
    raise exception 'That season doesn''t exist.';
  end if;
  update public.site_rounds set point_budget = s.point_budget, max_per_track = s.max_per_track,
                                nonvoters_keep_points = s.nonvoters_keep_points
   where season_key = p_key and closed_at is null and now() < closes_at;
  perform public.site_season_reschedule(p_key);
end;
$$;

-- Adds a round at the end of a season.
create or replace function public.add_site_season_round(p_key text, p_name text, p_prompt text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  s public.site_seasons%rowtype;
  last_vote timestamptz;
  opens timestamptz;
  closes timestamptz;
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
  select max(voting_closes_at) into last_vote from public.site_rounds where season_key = p_key;
  opens := greatest(now(), coalesce(last_vote, now()));
  closes := public.site_add_days(opens, s.submit_days);
  insert into public.site_rounds (season_key, name, prompt, opens_at, closes_at, votes_on_site, voting_closes_at,
                                  point_budget, max_per_track, nonvoters_keep_points)
  values (p_key, btrim(coalesce(p_name, '')), btrim(coalesce(p_prompt, '')), opens, closes, true,
          public.site_add_days(closes, s.vote_days), s.point_budget, s.max_per_track, s.nonvoters_keep_points)
  returning id into rid;
  return rid;
end;
$$;

-- Swaps a round that hasn't opened with the one before or after it (also
-- not opened), then lays the season out again.
create or replace function public.move_site_season_round(p_round uuid, p_earlier boolean)
returns void language plpgsql security definer set search_path = public as $$
declare
  r public.site_rounds%rowtype;
  o public.site_rounds%rowtype;
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can reorder rounds.';
  end if;
  select * into r from public.site_rounds where id = p_round;
  if not found or not exists (select 1 from public.site_seasons s where s.key = r.season_key) then
    raise exception 'That round isn''t in a season set up on the site.';
  end if;
  if now() >= r.opens_at then
    raise exception 'Only a round that hasn''t opened can move.';
  end if;
  if p_earlier then
    select * into o from public.site_rounds x where x.season_key = r.season_key and x.opens_at < r.opens_at
     order by x.opens_at desc limit 1;
  else
    select * into o from public.site_rounds x where x.season_key = r.season_key and x.opens_at > r.opens_at
     order by x.opens_at limit 1;
  end if;
  if not found or now() >= o.opens_at then
    raise exception 'That round can''t move that way.';
  end if;
  update public.site_rounds set opens_at = o.opens_at, closes_at = o.closes_at, voting_closes_at = o.voting_closes_at
   where id = r.id;
  update public.site_rounds set opens_at = r.opens_at, closes_at = r.closes_at, voting_closes_at = r.voting_closes_at
   where id = o.id;
  perform public.site_season_reschedule(r.season_key);
end;
$$;

-- Removes a round that hasn't opened (so it has no tracks), then lays the
-- season out again.
create or replace function public.remove_site_season_round(p_round uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  r public.site_rounds%rowtype;
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can remove a round.';
  end if;
  select * into r from public.site_rounds where id = p_round;
  if not found or not exists (select 1 from public.site_seasons s where s.key = r.season_key) then
    raise exception 'That round isn''t in a season set up on the site.';
  end if;
  if now() >= r.opens_at then
    raise exception 'A round that has opened can''t be removed.';
  end if;
  delete from public.site_rounds where id = p_round;
  perform public.site_season_reschedule(r.season_key);
end;
$$;

-- Who's playing a season, replaced as a whole.
create or replace function public.set_site_season_players(p_key text, p_players text[])
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can choose who''s playing.';
  end if;
  if not exists (select 1 from public.site_seasons where key = p_key) then
    raise exception 'That season doesn''t exist.';
  end if;
  if coalesce(cardinality(p_players), 0) < 2 then
    raise exception 'A season needs at least 2 players.';
  end if;
  delete from public.site_season_players where season_key = p_key and competitor_id <> all(p_players);
  insert into public.site_season_players (season_key, competitor_id)
  select distinct p_key, x from unnest(p_players) x
  on conflict do nothing;
end;
$$;

revoke all on function public.site_add_days(timestamptz, int) from public, anon, authenticated;
revoke all on function public.site_season_reschedule(text) from public, anon, authenticated;
revoke all on function public.site_season_shift(text, interval) from public, anon, authenticated;
revoke all on function public.site_round_finish_early(uuid) from public, anon, authenticated;
revoke all on function public.create_site_season(jsonb) from public, anon;
grant execute on function public.create_site_season(jsonb) to authenticated;
revoke all on function public.update_site_season(text, jsonb) from public, anon;
grant execute on function public.update_site_season(text, jsonb) to authenticated;
revoke all on function public.add_site_season_round(text, text, text) from public, anon;
grant execute on function public.add_site_season_round(text, text, text) to authenticated;
revoke all on function public.move_site_season_round(uuid, boolean) from public, anon;
grant execute on function public.move_site_season_round(uuid, boolean) to authenticated;
revoke all on function public.remove_site_season_round(uuid) from public, anon;
grant execute on function public.remove_site_season_round(uuid) to authenticated;
revoke all on function public.set_site_season_players(text, text[]) from public, anon;
grant execute on function public.set_site_season_players(text, text[]) to authenticated;

-- ---------------------------------------------------------------- more songs and downvotes
-- supabase/migrations/2026-10-25_more_songs.sql adds the same to the live project.
-- It replaces submit_track, my_submission_described, cast_ballot,
-- site_round_results, site_round_finish_early, site_rounds_voting_fixed,
-- create_site_season, update_site_season and add_site_season_round: their
-- definitions above are what the earlier migrations ran, and these, last, are
-- the ones that stand. README, More songs and downvotes.

alter table public.site_seasons add column if not exists songs_per_round smallint not null default 1;
alter table public.site_seasons add column if not exists downvotes smallint not null default 0;
alter table public.site_seasons add column if not exists max_down_per_track smallint not null default 0;
alter table public.site_seasons drop constraint if exists site_seasons_more_songs;
alter table public.site_seasons add constraint site_seasons_more_songs check (
  songs_per_round between 1 and 5 and downvotes between 0 and 20 and max_down_per_track between 0 and downvotes);

alter table public.site_rounds add column if not exists songs_per_round smallint not null default 1;
alter table public.site_rounds add column if not exists downvotes smallint not null default 0;
alter table public.site_rounds add column if not exists max_down_per_track smallint not null default 0;
alter table public.site_rounds drop constraint if exists site_rounds_more_songs;
alter table public.site_rounds add constraint site_rounds_more_songs check (
  songs_per_round between 1 and 5 and downvotes between 0 and 20 and max_down_per_track between 0 and downvotes);

-- A player may now have several tracks in a round (up to its
-- songs_per_round, which submit_track holds); the index keeps finding them
-- quick. The one-per-player rule was written without a name, so it's found
-- by what it is (the table's only unique constraint) rather than a guessed
-- name, which would miss silently.
do $$
declare c record;
begin
  for c in select conname from pg_constraint
            where conrelid = 'public.site_submission_owners'::regclass and contype = 'u' loop
    execute format('alter table public.site_submission_owners drop constraint %I', c.conname);
  end loop;
end $$;
create index if not exists site_submission_owners_round_user on public.site_submission_owners (round_id, user_id);

-- A vote can be a downvote now; a row is still either points or a comment.
-- Its checks were written without names too: all of them go, by kind, and
-- come back named, the comment's length included.
do $$
declare c record;
begin
  for c in select conname from pg_constraint
            where conrelid = 'public.site_votes'::regclass and contype = 'c' loop
    execute format('alter table public.site_votes drop constraint %I', c.conname);
  end loop;
end $$;
alter table public.site_votes add constraint site_votes_points_range check (points between -20 and 100);
alter table public.site_votes add constraint site_votes_comment_length check (char_length(comment) <= 2000);
alter table public.site_votes add constraint site_votes_points_or_comment check (points <> 0 or char_length(btrim(comment)) > 0);

-- The rules, as before, plus: how many songs a round takes can't change
-- once it has opened, and the downvotes freeze with the other voting rules
-- when submissions close.
create or replace function public.site_rounds_voting_fixed()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.votes_on_site is distinct from old.votes_on_site then
    raise exception 'Voting on the site is chosen when a round is opened, and can''t be changed after.';
  end if;
  if (new.point_budget, new.max_per_track, new.nonvoters_keep_points, new.downvotes, new.max_down_per_track)
       is distinct from (old.point_budget, old.max_per_track, old.nonvoters_keep_points, old.downvotes, old.max_down_per_track)
     and (old.closed_at is not null or now() >= old.closes_at) then
    raise exception 'The voting rules can''t change once submissions have closed.';
  end if;
  if new.songs_per_round is distinct from old.songs_per_round and now() >= old.opens_at then
    raise exception 'How many songs a round takes can''t change once it has opened.';
  end if;
  return new;
end;
$$;

-- What's wrong with a ballot, or null when it's fine, now with downvotes:
-- every upvote spent, downvotes optional up to their limit, each song held
-- to its caps, nothing on your own. Pure, so tests/test_live_voting.py runs
-- it against the real database.
create or replace function public.ballot_problem(p_budget int, p_max int, p_down int, p_down_max int,
                                                 p_points int[], p_own boolean[])
returns text language sql immutable set search_path = public as $$
  select case
    when coalesce(cardinality(p_points), 0) <> coalesce(cardinality(p_own), 0)
      then 'The ballot doesn''t add up. Reload the page and try again.'
    when exists (select 1 from unnest(p_points) p where p is null)
      then 'The ballot doesn''t add up. Reload the page and try again.'
    when exists (select 1 from unnest(p_points) p where p < 0) and coalesce(p_down, 0) = 0
      then 'This round has no downvotes.'
    when exists (select 1 from unnest(p_points) p where p > p_max)
      then format('At most %s points on one track.', p_max)
    when exists (select 1 from unnest(p_points) p where p < -p_down_max)
      then format('At most %s downvotes on one track.', p_down_max)
    when exists (select 1 from unnest(p_points, p_own) as t(p, own) where own and p <> 0)
      then 'You can''t give points to your own track.'
    when coalesce((select sum(p) from unnest(p_points) p where p > 0), 0) <> p_budget
      then format('Spend exactly %s points. This ballot has %s.', p_budget,
                  coalesce((select sum(p) from unnest(p_points) p where p > 0), 0))
    when coalesce((select -sum(p) from unnest(p_points) p where p < 0), 0) > p_down
      then format('At most %s downvotes in all. This ballot has %s.', p_down,
                  coalesce((select -sum(p) from unnest(p_points) p where p < 0), 0))
  end;
$$;

-- Takes a submission, as before, and now up to the round's songs_per_round
-- from each player. With one song a round, sending another still swaps it
-- (the tag stays); with more, a player removes one (withdraw_track) to
-- send another. Closes submissions early once every player has all theirs
-- in (Accelerated, Speedy).
create or replace function public.submit_track(p_round uuid, p_platform text, p_track text)
returns text language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  r public.site_rounds%rowtype;
  mine uuid;
  have int;
  new_tag text;
begin
  if not public.is_member() then
    raise exception 'Only league members can submit.';
  end if;
  select * into r from public.site_rounds where id = p_round for update;
  if not found then
    raise exception 'That round doesn''t exist.';
  end if;
  if now() < r.opens_at then
    raise exception 'This round hasn''t opened yet.';
  end if;
  if r.closed_at is not null or now() >= r.closes_at then
    raise exception 'Submissions for this round are closed.';
  end if;
  if exists (select 1 from public.site_seasons s where s.key = r.season_key)
     and not exists (select 1 from public.site_season_players p join public.members m on m.competitor_id = p.competitor_id
                      where p.season_key = r.season_key and m.user_id = uid) then
    raise exception 'You aren''t playing this season. Ask a commissioner to add you.';
  end if;
  if not ((p_platform = 'spotify'    and p_track ~ '^[A-Za-z0-9]{22}$') or
          (p_platform = 'youtube'    and p_track ~ '^[A-Za-z0-9_-]{11}$') or
          (p_platform = 'soundcloud' and p_track ~ '^[a-z0-9_-]{1,100}/[a-z0-9_-]{1,200}$')) then
    raise exception 'That isn''t a Spotify, YouTube or SoundCloud track the site can use.';
  end if;

  select count(*) into have from public.site_submission_owners o where o.round_id = p_round and o.user_id = uid;
  -- one song a round: sending again swaps it
  if r.songs_per_round = 1 and have > 0 then
    select o.submission_id into mine from public.site_submission_owners o
     where o.round_id = p_round and o.user_id = uid limit 1;
  end if;

  if exists (select 1 from public.site_submissions s
              where s.round_id = p_round and s.platform = p_platform and s.track = p_track
                and s.id is distinct from mine) then
    raise exception 'Someone has already submitted that track this round.';
  end if;

  if mine is not null then
    update public.site_submissions set platform = p_platform, track = p_track
     where id = mine returning tag into new_tag;
    return new_tag;
  end if;

  if have >= r.songs_per_round then
    raise exception 'You''ve sent all % of your tracks for this round. Remove one to send another.', r.songs_per_round;
  end if;
  if (select count(*) from public.site_submissions where round_id = p_round) >= 150 then
    raise exception 'This round is full.';
  end if;
  loop
    new_tag := substr('ABCDEFGHJKLMNPQRSTUVWXYZ', 1 + floor(random() * 24)::int, 1)
            || (2 + floor(random() * 8)::int)::text;
    exit when not exists (select 1 from public.site_submissions
                           where round_id = p_round and tag = new_tag);
  end loop;
  insert into public.site_submissions (round_id, tag, platform, track)
  values (p_round, new_tag, p_platform, p_track) returning id into mine;
  insert into public.site_submission_owners (submission_id, round_id, user_id)
  values (mine, p_round, uid);
  perform public.site_round_finish_early(p_round);
  return new_tag;
end;
$$;

-- Takes one of the caller's own tracks back, by its tag, while the round is
-- still open.
create or replace function public.withdraw_track(p_round uuid, p_tag text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.site_rounds
              where id = p_round and (closed_at is not null or now() >= closes_at)) then
    raise exception 'Submissions for this round are closed.';
  end if;
  delete from public.site_submissions s
   using public.site_submission_owners o
   where o.submission_id = s.id and o.round_id = p_round and o.user_id = auth.uid() and s.tag = p_tag;
end;
$$;

-- Whether every one of the caller's tracks in a round has its description
-- (the repeat check's fingerprint).
create or replace function public.my_submission_described(p_round uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select not exists (select 1 from public.site_submissions s
                       join public.site_submission_owners o on o.submission_id = s.id
                      where o.round_id = p_round and o.user_id = auth.uid()
                        and s.fp_for is distinct from s.platform || ':' || s.track);
$$;

-- The caller's ballot, as before, and now: none of their tracks takes
-- points, and the round's downvotes are allowed.
create or replace function public.cast_ballot(p_round uuid, p_ballot jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  r public.site_rounds%rowtype;
  mine uuid[];
  sids uuid[];
  pts int[];
  cmts text[];
  problem text;
begin
  if not public.is_member() then
    raise exception 'Only league members can vote.';
  end if;
  select * into r from public.site_rounds where id = p_round;
  if not found then
    raise exception 'That round doesn''t exist.';
  end if;
  if public.site_round_phase(p_round) <> 'voting' then
    raise exception 'Voting for this round isn''t open.';
  end if;
  select array_agg(o.submission_id) into mine from public.site_submission_owners o
   where o.round_id = p_round and o.user_id = uid;
  if mine is null then
    raise exception 'Only players with a track in this round can vote.';
  end if;
  if jsonb_typeof(p_ballot) is distinct from 'array' or jsonb_array_length(p_ballot) > 150 then
    raise exception 'The ballot doesn''t add up. Reload the page and try again.';
  end if;

  select coalesce(array_agg((e->>'submission')::uuid), '{}'),
         coalesce(array_agg((e->>'points')::int), '{}'),
         coalesce(array_agg(coalesce(btrim(e->>'comment'), '')), '{}')
    into sids, pts, cmts
    from jsonb_array_elements(p_ballot) e;

  if exists (select 1 from unnest(sids) s
              where s is null or not exists (select 1 from public.site_submissions x
                                              where x.id = s and x.round_id = p_round))
     or (select count(distinct s) from unnest(sids) s) <> cardinality(sids) then
    raise exception 'The ballot doesn''t add up. Reload the page and try again.';
  end if;
  if exists (select 1 from unnest(cmts) c where char_length(c) > 2000) then
    raise exception 'A comment can be at most 2000 characters.';
  end if;

  problem := public.ballot_problem(r.point_budget, r.max_per_track, r.downvotes, r.max_down_per_track, pts,
                                   array(select s = any(mine) from unnest(sids) s));
  if problem is not null then
    raise exception '%', problem;
  end if;

  delete from public.site_votes where round_id = p_round and user_id = uid;
  insert into public.site_votes (round_id, submission_id, user_id, points, comment)
  select p_round, t.sid, uid, t.p, t.c
    from unnest(sids, pts, cmts) as t(sid, p, c)
   where t.p <> 0 or t.c <> '';
  perform public.site_round_finish_early(p_round);
end;
$$;

-- The results, as before, and now: a submitter who didn't vote keeps only
-- the downvotes their track got, as Music League does (when the round says
-- not voting costs them).
create or replace function public.site_round_results(p_round uuid)
returns table (submission_id uuid, competitor_id text, points int, earned int, voted boolean)
language sql stable security definer set search_path = public as $$
  select s.id, m.competitor_id,
         case when exists (select 1 from public.site_votes v where v.round_id = p_round and v.user_id = o.user_id)
                   or r.nonvoters_keep_points
              then coalesce(t.total, 0) else coalesce(t.down, 0) end,
         coalesce(t.total, 0),
         exists (select 1 from public.site_votes v where v.round_id = p_round and v.user_id = o.user_id)
    from public.site_submissions s
    join public.site_rounds r on r.id = s.round_id
    left join public.site_submission_owners o on o.submission_id = s.id
    left join public.members m on m.user_id = o.user_id
    left join (select v.submission_id, sum(v.points)::int as total, sum(least(v.points, 0))::int as down
                 from public.site_votes v where v.round_id = p_round
                group by v.submission_id) t on t.submission_id = s.id
   where s.round_id = p_round and public.is_member()
     and public.site_round_phase(p_round) = 'finished';
$$;

-- Accelerated and Speedy, as before, and now: submissions close once every
-- player who has joined the site has all of the round's songs in.
create or replace function public.site_round_finish_early(p_round uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  r public.site_rounds%rowtype;
  s public.site_seasons%rowtype;
  saved interval;
begin
  select * into r from public.site_rounds where id = p_round for update;
  select * into s from public.site_seasons where key = r.season_key;
  if not found or s.timing = 'steady' then return; end if;
  if public.site_round_phase(p_round) = 'submitting' then
    if not exists (select 1 from public.site_season_players p join public.members m on m.competitor_id = p.competitor_id
                    where p.season_key = s.key)
       or exists (select 1 from public.site_season_players p join public.members m on m.competitor_id = p.competitor_id
                   where p.season_key = s.key
                     and (select count(*) from public.site_submission_owners o
                           where o.round_id = p_round and o.user_id = m.user_id) < r.songs_per_round) then
      return;
    end if;
    saved := r.closes_at - now();
    update public.site_rounds set closed_at = now() where id = p_round;
    if s.timing = 'speedy' then
      -- voting keeps its full length, so its deadline must not fall before
      -- the old submission deadline: that deadline becomes now too
      update public.site_rounds set closes_at = now(), voting_closes_at = voting_closes_at - saved where id = p_round;
      perform public.site_season_shift(s.key, saved);
    end if;
  elsif public.site_round_phase(p_round) = 'voting' then
    if exists (select 1 from public.site_submission_owners o
                where o.round_id = p_round
                  and not exists (select 1 from public.site_votes v where v.round_id = p_round and v.user_id = o.user_id)) then
      return;
    end if;
    saved := r.voting_closes_at - now();
    update public.site_rounds set voting_closed_at = now() where id = p_round;
    if s.timing = 'speedy' then
      perform public.site_season_shift(s.key, saved);
    end if;
  end if;
end;
$$;

-- Sets up a season, as before, and now with songs_per_round, downvotes and
-- max_down_per_track, which every round gets.
create or replace function public.create_site_season(p jsonb)
returns text language plpgsql security definer set search_path = public as $$
declare
  k text := p->>'key';
  s public.site_seasons%rowtype;
  first_close timestamptz;
  item jsonb;
  opens timestamptz;
  closes timestamptz;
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
  if jsonb_typeof(p->'players') is distinct from 'array' or jsonb_array_length(p->'players') < 2 then
    raise exception 'A season needs at least 2 players.';
  end if;
  if btrim(coalesce(p->>'name', '')) = '' then
    raise exception 'Give the season a name.';
  end if;
  if exists (select 1 from jsonb_array_elements(p->'rounds') e where btrim(coalesce(e->>'name', '')) = '') then
    raise exception 'Every round needs a name.';
  end if;
  first_close := (p->>'first_playlist_at')::timestamptz;
  if first_close is null or first_close <= now() then
    raise exception 'The first playlist has to be in the future.';
  end if;

  insert into public.site_seasons (key, name, description, point_budget, max_per_track, nonvoters_keep_points,
                                   timing, submit_days, vote_days, songs_per_round, downvotes, max_down_per_track)
  values (k, btrim(coalesce(p->>'name', '')), btrim(coalesce(p->>'description', '')),
          coalesce((p->>'point_budget')::smallint, 19), coalesce((p->>'max_per_track')::smallint, 5),
          coalesce((p->>'nonvoters_keep_points')::boolean, false), coalesce(p->>'timing', 'steady'),
          coalesce((p->>'submit_days')::smallint, 2), coalesce((p->>'vote_days')::smallint, 5),
          coalesce((p->>'songs_per_round')::smallint, 1), coalesce((p->>'downvotes')::smallint, 0),
          coalesce((p->>'max_down_per_track')::smallint, 0))
  returning * into s;
  insert into public.site_season_players (season_key, competitor_id)
  select distinct k, x from jsonb_array_elements_text(p->'players') x;

  for item in select e from jsonb_array_elements(p->'rounds') e loop
    n := n + 1;
    if n = 1 then
      closes := first_close;
      opens := greatest(now(), public.site_add_days(closes, -s.submit_days));
    else
      opens := public.site_add_days(closes, s.vote_days);
      closes := public.site_add_days(opens, s.submit_days);
    end if;
    insert into public.site_rounds (season_key, name, prompt, opens_at, closes_at, votes_on_site, voting_closes_at,
                                    point_budget, max_per_track, nonvoters_keep_points,
                                    songs_per_round, downvotes, max_down_per_track)
    values (k, btrim(coalesce(item->>'name', '')), btrim(coalesce(item->>'prompt', '')), opens, closes, true,
            public.site_add_days(closes, s.vote_days), s.point_budget, s.max_per_track, s.nonvoters_keep_points,
            s.songs_per_round, s.downvotes, s.max_down_per_track);
  end loop;
  return k;
end;
$$;

-- Changes a season, as before, and now: downvotes reach every round whose
-- submissions haven't closed, with the other rules; songs a round reach
-- only rounds that haven't opened.
create or replace function public.update_site_season(p_key text, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  s public.site_seasons%rowtype;
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can change a season.';
  end if;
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
    max_down_per_track = coalesce((p->>'max_down_per_track')::smallint, max_down_per_track)
   where key = p_key
  returning * into s;
  if not found then
    raise exception 'That season doesn''t exist.';
  end if;
  update public.site_rounds set point_budget = s.point_budget, max_per_track = s.max_per_track,
                                nonvoters_keep_points = s.nonvoters_keep_points,
                                downvotes = s.downvotes, max_down_per_track = s.max_down_per_track
   where season_key = p_key and closed_at is null and now() < closes_at;
  update public.site_rounds set songs_per_round = s.songs_per_round
   where season_key = p_key and now() < opens_at;
  perform public.site_season_reschedule(p_key);
end;
$$;

-- Adds a round at the end of a season, as before, with the season's songs
-- a round and downvotes.
create or replace function public.add_site_season_round(p_key text, p_name text, p_prompt text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  s public.site_seasons%rowtype;
  last_vote timestamptz;
  opens timestamptz;
  closes timestamptz;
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
  select max(voting_closes_at) into last_vote from public.site_rounds where season_key = p_key;
  opens := greatest(now(), coalesce(last_vote, now()));
  closes := public.site_add_days(opens, s.submit_days);
  insert into public.site_rounds (season_key, name, prompt, opens_at, closes_at, votes_on_site, voting_closes_at,
                                  point_budget, max_per_track, nonvoters_keep_points,
                                  songs_per_round, downvotes, max_down_per_track)
  values (p_key, btrim(coalesce(p_name, '')), btrim(coalesce(p_prompt, '')), opens, closes, true,
          public.site_add_days(closes, s.vote_days), s.point_budget, s.max_per_track, s.nonvoters_keep_points,
          s.songs_per_round, s.downvotes, s.max_down_per_track)
  returning id into rid;
  return rid;
end;
$$;

revoke all on function public.ballot_problem(int, int, int, int, int[], boolean[]) from public, anon, authenticated;
revoke all on function public.withdraw_track(uuid, text) from public, anon;
grant execute on function public.withdraw_track(uuid, text) to authenticated;

-- ---------------------------------------------------------------- commissioner extras
-- supabase/migrations/2026-10-25_extras.sql adds the same to the live project.
-- It replaces submit_track, site_rounds_export, my_submission,
-- my_notification_choices, set_notification_choice, create_site_season, update_site_season and
-- add_site_season_round: their definitions above are what the earlier
-- migrations ran, and these, last, are the ones that stand. README,
-- Commissioner extras.

-- Which services a round takes, and what it does about a repeat within it:
-- 'off' (no warning), 'warn' (as before), 'block_song' (refuse the same
-- song) or 'block_artist' (refuse the same artist too).
alter table public.site_seasons add column if not exists services text[] not null default '{spotify,youtube,soundcloud}';
alter table public.site_seasons add column if not exists repeat_rule text not null default 'warn';
alter table public.site_seasons drop constraint if exists site_seasons_extras;
alter table public.site_seasons add constraint site_seasons_extras check (
  cardinality(services) between 1 and 3 and services <@ array['spotify', 'youtube', 'soundcloud']
  and repeat_rule in ('off', 'warn', 'block_song', 'block_artist'));
alter table public.site_rounds add column if not exists services text[] not null default '{spotify,youtube,soundcloud}';
alter table public.site_rounds add column if not exists repeat_rule text not null default 'warn';
alter table public.site_rounds drop constraint if exists site_rounds_extras;
alter table public.site_rounds add constraint site_rounds_extras check (
  cardinality(services) between 1 and 3 and services <@ array['spotify', 'youtube', 'soundcloud']
  and repeat_rule in ('off', 'warn', 'block_song', 'block_artist'));

-- A submitter's note on their track, in a round voted on the site. It
-- shows with the tracks once submissions close, as the track does, and is
-- named with it once voting closes.
alter table public.site_submissions add column if not exists note text not null default '';
alter table public.site_submissions drop constraint if exists site_submissions_note_length;
alter table public.site_submissions add constraint site_submissions_note_length check (char_length(note) <= 1000);

-- Messages from the commissioners, pushed to everyone who has
-- notifications on, and on Home for a week.
create table if not exists public.site_announcements (
  id         uuid primary key default gen_random_uuid(),
  body       text not null check (char_length(btrim(body)) between 1 and 1000),
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  pushed_at  timestamptz
);
alter table public.site_announcements enable row level security;
drop policy if exists "members read announcements" on public.site_announcements;
create policy "members read announcements" on public.site_announcements
  for select to authenticated using (public.is_member());
revoke all on table public.site_announcements from anon, authenticated;
grant select on table public.site_announcements to authenticated;

alter table public.reminder_settings add column if not exists announcements boolean not null default true;

-- Takes a submission, as before, and now: only from a service the round
-- takes, and, in a round that blocks repeats, only through
-- submit_described, which checks the track against the round first.
create or replace function public.submit_track(p_round uuid, p_platform text, p_track text)
returns text language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  r public.site_rounds%rowtype;
  mine uuid;
  have int;
  new_tag text;
begin
  if not public.is_member() then
    raise exception 'Only league members can submit.';
  end if;
  select * into r from public.site_rounds where id = p_round for update;
  if not found then
    raise exception 'That round doesn''t exist.';
  end if;
  if now() < r.opens_at then
    raise exception 'This round hasn''t opened yet.';
  end if;
  if r.closed_at is not null or now() >= r.closes_at then
    raise exception 'Submissions for this round are closed.';
  end if;
  if exists (select 1 from public.site_seasons s where s.key = r.season_key)
     and not exists (select 1 from public.site_season_players p join public.members m on m.competitor_id = p.competitor_id
                      where p.season_key = r.season_key and m.user_id = uid) then
    raise exception 'You aren''t playing this season. Ask a commissioner to add you.';
  end if;
  if not ((p_platform = 'spotify'    and p_track ~ '^[A-Za-z0-9]{22}$') or
          (p_platform = 'youtube'    and p_track ~ '^[A-Za-z0-9_-]{11}$') or
          (p_platform = 'soundcloud' and p_track ~ '^[a-z0-9_-]{1,100}/[a-z0-9_-]{1,200}$')) then
    raise exception 'That isn''t a Spotify, YouTube or SoundCloud track the site can use.';
  end if;
  if not (p_platform = any(r.services)) then
    raise exception 'This round takes % tracks only.',
      (select string_agg(case x when 'spotify' then 'Spotify' when 'youtube' then 'YouTube' else 'SoundCloud' end, ' and ')
         from unnest(r.services) x);
  end if;
  if r.repeat_rule in ('block_song', 'block_artist') and current_setting('pfml.checked_round', true) is distinct from p_round::text then
    raise exception 'This round checks repeats as a track goes in. Reload the page and send it again.';
  end if;

  select count(*) into have from public.site_submission_owners o where o.round_id = p_round and o.user_id = uid;
  -- one song a round: sending again swaps it
  if r.songs_per_round = 1 and have > 0 then
    select o.submission_id into mine from public.site_submission_owners o
     where o.round_id = p_round and o.user_id = uid limit 1;
  end if;

  if exists (select 1 from public.site_submissions s
              where s.round_id = p_round and s.platform = p_platform and s.track = p_track
                and s.id is distinct from mine) then
    raise exception 'Someone has already submitted that track this round.';
  end if;

  if mine is not null then
    update public.site_submissions set platform = p_platform, track = p_track
     where id = mine returning tag into new_tag;
    return new_tag;
  end if;

  if have >= r.songs_per_round then
    raise exception 'You''ve sent all % of your tracks for this round. Remove one to send another.', r.songs_per_round;
  end if;
  if (select count(*) from public.site_submissions where round_id = p_round) >= 150 then
    raise exception 'This round is full.';
  end if;
  loop
    new_tag := substr('ABCDEFGHJKLMNPQRSTUVWXYZ', 1 + floor(random() * 24)::int, 1)
            || (2 + floor(random() * 8)::int)::text;
    exit when not exists (select 1 from public.site_submissions
                           where round_id = p_round and tag = new_tag);
  end loop;
  insert into public.site_submissions (round_id, tag, platform, track)
  values (p_round, new_tag, p_platform, p_track) returning id into mine;
  insert into public.site_submission_owners (submission_id, round_id, user_id)
  values (mine, p_round, uid);
  perform public.site_round_finish_early(p_round);
  return new_tag;
end;
$$;

-- Takes a submission with its description (the repeat check's fingerprint,
-- worked out on the page), checking it against the tracks already in the
-- round first when the round blocks repeats: the same song (the exact
-- track, another version, or the same song) for 'block_song', and the same
-- artist too for 'block_artist'. The caller's track a send would swap
-- doesn't count. Then saves the description with the track.
create or replace function public.submit_described(p_round uuid, p_platform text, p_track text,
                                                   p_song text, p_names text[], p_text text)
returns text language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  r public.site_rounds%rowtype;
  kinds text[];
  new_tag text;
begin
  if not public.is_member() then
    raise exception 'Only league members can submit.';
  end if;
  if not public.fp_ok(p_song, p_names, p_text) then
    raise exception 'That description of the track can''t be used.';
  end if;
  -- one at a time per round, so two of the same can't both get past the check
  select * into r from public.site_rounds where id = p_round for update;
  if not found then
    raise exception 'That round doesn''t exist.';
  end if;
  if r.repeat_rule in ('block_song', 'block_artist') then
    select coalesce(array_agg(distinct x.kind) filter (where x.kind is not null), '{}'::text[]) into kinds
      from (select public.fp_kind(p_platform, p_track, coalesce(p_song, ''), coalesce(p_names, '{}'::text[]), coalesce(p_text, ''),
                                  s.platform, s.track,
                                  case when d.described then s.fp_song else '' end,
                                  case when d.described then s.fp_names else '{}'::text[] end,
                                  case when d.described then s.fp_text else '' end) as kind
              from public.site_submissions s
              cross join lateral (select s.fp_for is not distinct from s.platform || ':' || s.track as described) d
             where s.round_id = p_round
               and not (r.songs_per_round = 1 and exists (select 1 from public.site_submission_owners o
                                                           where o.submission_id = s.id and o.user_id = uid))) x;
    if kinds && array['track', 'version', 'song'] then
      raise exception 'This round doesn''t take a song that''s already in it.';
    end if;
    if r.repeat_rule = 'block_artist' and kinds && array['artist'] then
      raise exception 'This round doesn''t take an artist who''s already in it.';
    end if;
  end if;
  perform set_config('pfml.checked_round', p_round::text, true);
  new_tag := public.submit_track(p_round, p_platform, p_track);
  perform set_config('pfml.checked_round', '', true);
  update public.site_submissions s
     set fp_song = coalesce(p_song, ''), fp_names = coalesce(p_names, '{}'::text[]),
         fp_text = coalesce(p_text, ''), fp_for = s.platform || ':' || s.track
    from public.site_submission_owners o
   where o.submission_id = s.id and o.round_id = p_round and o.user_id = uid and s.tag = new_tag;
  return new_tag;
end;
$$;

-- The caller's own tracks for a round, with their notes.
drop function if exists public.my_submission(uuid);
create or replace function public.my_submission(p_round uuid)
returns table (tag text, platform text, track text, note text)
language sql stable security definer set search_path = public as $$
  select s.tag, s.platform, s.track, s.note
    from public.site_submissions s
    join public.site_submission_owners o on o.submission_id = s.id
   where o.round_id = p_round and o.user_id = auth.uid()
   order by s.tag;
$$;

-- The note on one of the caller's own tracks, while submissions are open,
-- in a round voted on the site.
create or replace function public.set_submission_note(p_round uuid, p_tag text, p_note text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_member() then
    raise exception 'Only league members can submit.';
  end if;
  if not exists (select 1 from public.site_rounds where id = p_round and votes_on_site) then
    raise exception 'Notes are for rounds voted on the site.';
  end if;
  if exists (select 1 from public.site_rounds
              where id = p_round and (closed_at is not null or now() >= closes_at)) then
    raise exception 'Submissions for this round are closed.';
  end if;
  if char_length(coalesce(p_note, '')) > 1000 then
    raise exception 'A note can be at most 1000 characters.';
  end if;
  update public.site_submissions s set note = btrim(coalesce(p_note, ''))
    from public.site_submission_owners o
   where o.submission_id = s.id and o.round_id = p_round and o.user_id = auth.uid() and s.tag = p_tag;
end;
$$;

-- A commissioner's announcement, and taking one down.
create or replace function public.post_announcement(p_body text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  aid uuid;
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can post an announcement.';
  end if;
  if char_length(btrim(coalesce(p_body, ''))) not between 1 and 1000 then
    raise exception 'An announcement is 1 to 1000 characters.';
  end if;
  insert into public.site_announcements (body, created_by) values (btrim(p_body), auth.uid()) returning id into aid;
  return aid;
end;
$$;

create or replace function public.delete_announcement(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can take an announcement down.';
  end if;
  delete from public.site_announcements where id = p_id;
end;
$$;

-- For the sender only: announcements not pushed yet (from the last day),
-- each with every member who has a device and wants announcements, and
-- marked pushed in the same step, so none goes twice.
create or replace function public.announcements_claim()
returns table (announcement_id uuid, body text, author text, user_id uuid, subscriptions jsonb)
language plpgsql security definer set search_path = public as $$
#variable_conflict use_column
begin
  perform pg_advisory_xact_lock(hashtext('pfml.announcements_claim'));
  return query
  with fresh as (
    update public.site_announcements a set pushed_at = now()
     where a.pushed_at is null and a.created_at > now() - interval '1 day'
    returning a.id, a.body, a.created_by)
  select f.id, f.body,
         coalesce((select p.name from public.members am join public.players p on p.competitor_id = am.competitor_id
                    where am.user_id = f.created_by), 'A commissioner'),
         m.user_id,
         (select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth)), '[]'::jsonb)
            from public.push_subscriptions s where s.user_id = m.user_id)
    from fresh f cross join public.members m
   where exists (select 1 from public.push_subscriptions s where s.user_id = m.user_id)
     and coalesce((select rs.announcements from public.reminder_settings rs where rs.user_id = m.user_id), true);
end;
$$;

-- The caller's notification choices, now with announcements.
drop function if exists public.my_notification_choices();
create or replace function public.my_notification_choices()
returns table (round_open boolean, playlist_ready boolean, replies boolean, reactions boolean, voting boolean,
               announcements boolean)
language sql stable security definer set search_path = public as $$
  select coalesce(s.round_open, true), coalesce(s.playlist_ready, true), coalesce(s.replies, true),
         coalesce(s.reactions, true), coalesce(s.voting, true), coalesce(s.announcements, true)
    from (select 1) one
    left join public.reminder_settings s on s.user_id = auth.uid()
   where public.is_member();
$$;

create or replace function public.set_notification_choice(p_kind text, p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_member() then
    raise exception 'Only league members have notifications.';
  end if;
  if p_kind is null or p_kind not in ('round_open', 'playlist_ready', 'replies', 'reactions', 'voting', 'announcements') or p_on is null then
    raise exception 'That isn''t a notification you can turn on or off.';
  end if;
  insert into public.reminder_settings (user_id) values (auth.uid()) on conflict (user_id) do nothing;
  execute format('update public.reminder_settings set %I = $1 where user_id = $2', p_kind) using p_on, auth.uid();
end;
$$;

-- Sets up a season, as before, and now with services and repeat_rule,
-- which every round gets.
create or replace function public.create_site_season(p jsonb)
returns text language plpgsql security definer set search_path = public as $$
declare
  k text := p->>'key';
  s public.site_seasons%rowtype;
  first_close timestamptz;
  item jsonb;
  opens timestamptz;
  closes timestamptz;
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
  if jsonb_typeof(p->'players') is distinct from 'array' or jsonb_array_length(p->'players') < 2 then
    raise exception 'A season needs at least 2 players.';
  end if;
  if btrim(coalesce(p->>'name', '')) = '' then
    raise exception 'Give the season a name.';
  end if;
  if exists (select 1 from jsonb_array_elements(p->'rounds') e where btrim(coalesce(e->>'name', '')) = '') then
    raise exception 'Every round needs a name.';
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
  insert into public.site_season_players (season_key, competitor_id)
  select distinct k, x from jsonb_array_elements_text(p->'players') x;

  for item in select e from jsonb_array_elements(p->'rounds') e loop
    n := n + 1;
    if n = 1 then
      closes := first_close;
      opens := greatest(now(), public.site_add_days(closes, -s.submit_days));
    else
      opens := public.site_add_days(closes, s.vote_days);
      closes := public.site_add_days(opens, s.submit_days);
    end if;
    insert into public.site_rounds (season_key, name, prompt, opens_at, closes_at, votes_on_site, voting_closes_at,
                                    point_budget, max_per_track, nonvoters_keep_points,
                                    songs_per_round, downvotes, max_down_per_track, services, repeat_rule)
    values (k, btrim(coalesce(item->>'name', '')), btrim(coalesce(item->>'prompt', '')), opens, closes, true,
            public.site_add_days(closes, s.vote_days), s.point_budget, s.max_per_track, s.nonvoters_keep_points,
            s.songs_per_round, s.downvotes, s.max_down_per_track, s.services, s.repeat_rule);
  end loop;
  return k;
end;
$$;

-- Changes a season, as before, and now: services and the repeat rule reach
-- every round whose submissions haven't closed.
create or replace function public.update_site_season(p_key text, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  s public.site_seasons%rowtype;
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can change a season.';
  end if;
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
  update public.site_rounds set point_budget = s.point_budget, max_per_track = s.max_per_track,
                                nonvoters_keep_points = s.nonvoters_keep_points,
                                downvotes = s.downvotes, max_down_per_track = s.max_down_per_track,
                                services = s.services, repeat_rule = s.repeat_rule
   where season_key = p_key and closed_at is null and now() < closes_at;
  update public.site_rounds set songs_per_round = s.songs_per_round
   where season_key = p_key and now() < opens_at;
  perform public.site_season_reschedule(p_key);
end;
$$;

-- Adds a round at the end of a season, as before, with the season's
-- services and repeat rule.
create or replace function public.add_site_season_round(p_key text, p_name text, p_prompt text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  s public.site_seasons%rowtype;
  last_vote timestamptz;
  opens timestamptz;
  closes timestamptz;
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
  select max(voting_closes_at) into last_vote from public.site_rounds where season_key = p_key;
  opens := greatest(now(), coalesce(last_vote, now()));
  closes := public.site_add_days(opens, s.submit_days);
  insert into public.site_rounds (season_key, name, prompt, opens_at, closes_at, votes_on_site, voting_closes_at,
                                  point_budget, max_per_track, nonvoters_keep_points,
                                  songs_per_round, downvotes, max_down_per_track, services, repeat_rule)
  values (p_key, btrim(coalesce(p_name, '')), btrim(coalesce(p_prompt, '')), opens, closes, true,
          public.site_add_days(closes, s.vote_days), s.point_budget, s.max_per_track, s.nonvoters_keep_points,
          s.songs_per_round, s.downvotes, s.max_down_per_track, s.services, s.repeat_rule)
  returning id into rid;
  return rid;
end;
$$;

-- Finished rounds voted here, for publish.py, as before, and now with each
-- track's note (the build shows it as Music League's submitter comment).
create or replace function public.site_rounds_export()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'rounds', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', r.id, 'season_key', r.season_key, 'name', r.name, 'prompt', r.prompt,
        'created_at', r.opens_at, 'voting_ended_at', coalesce(r.voting_closed_at, r.voting_closes_at),
        'spotify_playlist', r.spotify_playlist, 'point_budget', r.point_budget,
        'nonvoters_keep_points', r.nonvoters_keep_points,
        'submissions', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', s.id, 'tag', s.tag, 'platform', s.platform, 'track', s.track,
            'title', s.title, 'artist', s.artist, 'spotify_match', s.spotify_match,
            'position', s.position, 'note', s.note, 'submitter', m.competitor_id) order by s.tag)
            from public.site_submissions s
            left join public.site_submission_owners o on o.submission_id = s.id
            left join public.members m on m.user_id = o.user_id
           where s.round_id = r.id), '[]'::jsonb),
        'votes', coalesce((
          select jsonb_agg(jsonb_build_object(
            'submission', v.submission_id, 'voter', m.competitor_id, 'points', v.points,
            'comment', v.comment, 'cast_at', v.cast_at) order by v.submission_id, m.competitor_id)
            from public.site_votes v
            join public.members m on m.user_id = v.user_id
           where v.round_id = r.id), '[]'::jsonb)
      ) order by r.opens_at, r.created_at)
        from public.site_rounds r
       where r.votes_on_site and public.site_round_phase(r.id) = 'finished'), '[]'::jsonb),
    'players', coalesce((select jsonb_object_agg(p.competitor_id, p.name) from public.players p), '{}'::jsonb),
    'seasons', coalesce((select jsonb_object_agg(s.key, s.name) from public.site_seasons s), '{}'::jsonb));
$$;

revoke all on function public.my_submission(uuid) from public, anon;
grant execute on function public.my_submission(uuid) to authenticated;
revoke all on function public.submit_described(uuid, text, text, text, text[], text) from public, anon;
grant execute on function public.submit_described(uuid, text, text, text, text[], text) to authenticated;
revoke all on function public.set_submission_note(uuid, text, text) from public, anon;
grant execute on function public.set_submission_note(uuid, text, text) to authenticated;
revoke all on function public.post_announcement(text) from public, anon;
grant execute on function public.post_announcement(text) to authenticated;
revoke all on function public.delete_announcement(uuid) from public, anon;
grant execute on function public.delete_announcement(uuid) to authenticated;
revoke all on function public.announcements_claim() from public, anon, authenticated;
grant execute on function public.announcements_claim() to service_role;
revoke all on function public.my_notification_choices() from public, anon;
grant execute on function public.my_notification_choices() to authenticated;

-- ---------------------------------------------------------------- deleting a round
-- supabase/migrations/2026-10-25_delete_round.sql adds the same to the live
-- project. It drops the admin's direct delete policy (above), so these
-- functions are the one way to delete a round. README, Deleting a round.

drop policy if exists "admin deletes site rounds" on public.site_rounds;

-- Why a round can't be deleted, or null when it can. One rule for the list
-- and the delete. A round the league really played never qualifies: one
-- voted on the site, one in a season set up on the site (Seasons removes
-- those), one still taking tracks, one with playlists, or one more than one
-- player sent tracks to. What's left is an empty round or a test.
create or replace function public.site_round_delete_problem(p_round uuid)
returns text language sql stable security definer set search_path = public as $$
  select case
    when r.id is null then 'That round doesn''t exist.'
    when r.votes_on_site or exists (select 1 from public.site_seasons s where s.key = r.season_key)
      then 'A round in a season played on the site is removed under Seasons, before it opens.'
    when r.closed_at is null and r.closes_at > now()
      then 'This round is still taking tracks. Close it first.'
    when r.playlists_built_at is not null or r.spotify_playlist is not null or r.youtube_playlist is not null
      then 'This round has playlists, so it was played. It can''t be deleted.'
    when (select count(distinct o.user_id) from public.site_submission_owners o where o.round_id = r.id) > 1
      then 'More than one player sent tracks to this round, so it was played. It can''t be deleted.'
    when exists (select 1 from public.site_votes v where v.round_id = r.id)
      then 'This round has votes, so it was played. It can''t be deleted.'
  end
  from (select 1) one
  left join public.site_rounds r on r.id = p_round;
$$;

-- For the admin's Commissioner page: the rounds that can be deleted, with
-- how many tracks each would take with it.
create or replace function public.deletable_site_rounds()
returns table (round_id uuid, tracks int)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then
    raise exception 'Only the admin can delete a round.';
  end if;
  return query
    select r.id, (select count(*)::int from public.site_submissions s where s.round_id = r.id)
      from public.site_rounds r
     where public.site_round_delete_problem(r.id) is null;
end;
$$;

-- The admin deletes one. The round is locked first, so nothing changes it
-- between the check and the delete. Its tracks and anything else tied to it
-- go with it (on delete cascade). Returns its name.
create or replace function public.delete_site_round(p_round uuid)
returns text language plpgsql security definer set search_path = public as $$
declare
  problem text;
  gone text;
begin
  if not public.is_admin() then
    raise exception 'Only the admin can delete a round.';
  end if;
  perform 1 from public.site_rounds where id = p_round for update;
  problem := public.site_round_delete_problem(p_round);
  if problem is not null then
    raise exception '%', problem;
  end if;
  delete from public.site_rounds where id = p_round returning name into gone;
  return gone;
end;
$$;

revoke all on function public.site_round_delete_problem(uuid) from public, anon, authenticated;
revoke all on function public.deletable_site_rounds() from public, anon;
grant execute on function public.deletable_site_rounds() to authenticated;
revoke all on function public.delete_site_round(uuid) from public, anon;
grant execute on function public.delete_site_round(uuid) to authenticated;

-- ---------------------------------------------------------------- notes shown when chosen
-- supabase/migrations/2026-10-25_note_toggle.sql adds the same to the live
-- project. Notes move to their own table so the database can hide them
-- during voting; the note column added above is dropped here. It replaces
-- my_submission, set_submission_note and site_rounds_export: these, last,
-- are the ones that stand. README, Commissioner extras, Notes.

create table if not exists public.site_submission_notes (
  submission_id uuid primary key references public.site_submissions (id) on delete cascade,
  round_id      uuid not null references public.site_rounds (id) on delete cascade,
  note          text not null check (char_length(note) between 1 and 1000),
  in_voting     boolean not null default false   -- shown to voters while they vote
);
create index if not exists site_submission_notes_round on public.site_submission_notes (round_id);

alter table public.site_submission_notes enable row level security;
drop policy if exists "members read the notes they may see" on public.site_submission_notes;
create policy "members read the notes they may see" on public.site_submission_notes
  for select to authenticated using (
    public.is_member() and (
      public.site_round_phase(round_id) = 'finished'
      or (in_voting and public.site_round_phase(round_id) = 'voting')));
revoke all on table public.site_submission_notes from anon, authenticated;
grant select on table public.site_submission_notes to authenticated;

-- Any note already written moves over (hidden until the results, the new
-- default), and the old column goes, so it can't be read during voting.
do $$
begin
  if exists (select 1 from information_schema.columns
              where table_schema = 'public' and table_name = 'site_submissions' and column_name = 'note') then
    insert into public.site_submission_notes (submission_id, round_id, note)
    select id, round_id, btrim(note) from public.site_submissions where btrim(note) <> ''
    on conflict (submission_id) do nothing;
    alter table public.site_submissions drop column note;
  end if;
end $$;

-- The caller's own tracks for a round, with their notes and the switch.
drop function if exists public.my_submission(uuid);
create or replace function public.my_submission(p_round uuid)
returns table (tag text, platform text, track text, note text, note_in_voting boolean)
language sql stable security definer set search_path = public as $$
  select s.tag, s.platform, s.track, coalesce(n.note, ''), coalesce(n.in_voting, false)
    from public.site_submissions s
    join public.site_submission_owners o on o.submission_id = s.id
    left join public.site_submission_notes n on n.submission_id = s.id
   where o.round_id = p_round and o.user_id = auth.uid()
   order by s.tag;
$$;

-- The note on one of the caller's own tracks, and whether voters see it
-- while they vote, while submissions are open, in a round voted on the site.
-- An empty note clears it. Someone else's tag changes nothing.
drop function if exists public.set_submission_note(uuid, text, text);
create or replace function public.set_submission_note(p_round uuid, p_tag text, p_note text, p_in_voting boolean)
returns void language plpgsql security definer set search_path = public as $$
declare
  sid uuid;
  body text := btrim(coalesce(p_note, ''));
begin
  if not public.is_member() then
    raise exception 'Only league members can submit.';
  end if;
  if not exists (select 1 from public.site_rounds where id = p_round and votes_on_site) then
    raise exception 'Notes are for rounds voted on the site.';
  end if;
  if exists (select 1 from public.site_rounds
              where id = p_round and (closed_at is not null or now() >= closes_at)) then
    raise exception 'Submissions for this round are closed.';
  end if;
  if char_length(body) > 1000 then
    raise exception 'A note can be at most 1000 characters.';
  end if;
  select s.id into sid
    from public.site_submissions s
    join public.site_submission_owners o on o.submission_id = s.id
   where o.round_id = p_round and o.user_id = auth.uid() and s.tag = p_tag;
  if sid is null then
    return;
  end if;
  if body = '' then
    delete from public.site_submission_notes where submission_id = sid;
  else
    insert into public.site_submission_notes (submission_id, round_id, note, in_voting)
    values (sid, p_round, body, coalesce(p_in_voting, false))
    on conflict (submission_id) do update set note = excluded.note, in_voting = excluded.in_voting;
  end if;
end;
$$;

-- What publish.py fetches once a round's voting has closed, now with each
-- track's note from its new table (the build shows it as Music League's
-- submitter comment).
create or replace function public.site_rounds_export()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'rounds', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', r.id, 'season_key', r.season_key, 'name', r.name, 'prompt', r.prompt,
        'created_at', r.opens_at, 'voting_ended_at', coalesce(r.voting_closed_at, r.voting_closes_at),
        'spotify_playlist', r.spotify_playlist, 'point_budget', r.point_budget,
        'nonvoters_keep_points', r.nonvoters_keep_points,
        'submissions', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', s.id, 'tag', s.tag, 'platform', s.platform, 'track', s.track,
            'title', s.title, 'artist', s.artist, 'spotify_match', s.spotify_match,
            'position', s.position, 'note', coalesce(n.note, ''), 'submitter', m.competitor_id) order by s.tag)
            from public.site_submissions s
            left join public.site_submission_notes n on n.submission_id = s.id
            left join public.site_submission_owners o on o.submission_id = s.id
            left join public.members m on m.user_id = o.user_id
           where s.round_id = r.id), '[]'::jsonb),
        'votes', coalesce((
          select jsonb_agg(jsonb_build_object(
            'submission', v.submission_id, 'voter', m.competitor_id, 'points', v.points,
            'comment', v.comment, 'cast_at', v.cast_at) order by v.submission_id, m.competitor_id)
            from public.site_votes v
            join public.members m on m.user_id = v.user_id
           where v.round_id = r.id), '[]'::jsonb)
      ) order by r.opens_at, r.created_at)
        from public.site_rounds r
       where r.votes_on_site and public.site_round_phase(r.id) = 'finished'), '[]'::jsonb),
    'players', coalesce((select jsonb_object_agg(p.competitor_id, p.name) from public.players p), '{}'::jsonb),
    'seasons', coalesce((select jsonb_object_agg(s.key, s.name) from public.site_seasons s), '{}'::jsonb));
$$;

revoke all on function public.my_submission(uuid) from public, anon;
grant execute on function public.my_submission(uuid) to authenticated;
revoke all on function public.set_submission_note(uuid, text, text, boolean) from public, anon;
grant execute on function public.set_submission_note(uuid, text, text, boolean) to authenticated;
revoke all on function public.site_rounds_export() from public, anon, authenticated;
grant execute on function public.site_rounds_export() to service_role;

-- ---------------------------------------------------------------- track details
-- supabase/migrations/2026-10-26_track_details.sql adds the same to the live
-- project. README, Listening on the round page.

alter table public.site_submissions add column if not exists seconds integer
  check (seconds between 1 and 86400);
alter table public.site_submissions add column if not exists album text
  check (char_length(album) <= 300);
alter table public.site_submissions add column if not exists year smallint
  check (year between 1000 and 2100);

-- ---------------------------------------------------------------- ballot drafts
-- supabase/migrations/2026-10-27_ballot_drafts.sql adds the same to the live
-- project. README, Voting on the site, Drafts.

create table if not exists public.site_ballot_drafts (
  round_id   uuid not null references public.site_rounds (id) on delete cascade,
  user_id    uuid not null references auth.users (id) on delete cascade,
  ballot     jsonb not null,            -- [{submission, points, comment}], as cast_ballot takes it
  saved_at   timestamptz not null default now(),
  primary key (round_id, user_id)
);

alter table public.site_ballot_drafts enable row level security;
revoke all on table public.site_ballot_drafts from anon, authenticated;

-- What's wrong with a ballot that isn't finished yet, or null when it's
-- fine: ballot_problem's rules, except that it may have fewer points than
-- the budget, never more. Pure, so tests/test_live_ballot_drafts.py runs it
-- against the real database.
create or replace function public.draft_problem(p_budget int, p_max int, p_down int, p_down_max int,
                                                p_points int[], p_own boolean[])
returns text language sql immutable set search_path = public as $$
  select case
    when coalesce(cardinality(p_points), 0) <> coalesce(cardinality(p_own), 0)
      then 'The ballot doesn''t add up. Reload the page and try again.'
    when exists (select 1 from unnest(p_points) p where p is null)
      then 'The ballot doesn''t add up. Reload the page and try again.'
    when exists (select 1 from unnest(p_points) p where p < 0) and coalesce(p_down, 0) = 0
      then 'This round has no downvotes.'
    when exists (select 1 from unnest(p_points) p where p > p_max)
      then format('At most %s points on one track.', p_max)
    when exists (select 1 from unnest(p_points) p where p < -p_down_max)
      then format('At most %s downvotes on one track.', p_down_max)
    when exists (select 1 from unnest(p_points, p_own) as t(p, own) where own and p <> 0)
      then 'You can''t give points to your own track.'
    when coalesce((select sum(p) from unnest(p_points) p where p > 0), 0) > p_budget
      then format('At most %s points in all. This ballot has %s.', p_budget,
                  coalesce((select sum(p) from unnest(p_points) p where p > 0), 0))
    when coalesce((select -sum(p) from unnest(p_points) p where p < 0), 0) > p_down
      then format('At most %s downvotes in all. This ballot has %s.', p_down,
                  coalesce((select -sum(p) from unnest(p_points) p where p < 0), 0))
  end;
$$;

-- Saves the caller's draft for a round, replacing any earlier one, while
-- its voting is open; only a player with a track in it. The same checks as
-- cast_ballot but for the total. Returns when it was saved.
create or replace function public.save_ballot_draft(p_round uuid, p_ballot jsonb)
returns timestamptz language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  r public.site_rounds%rowtype;
  mine uuid[];
  sids uuid[];
  pts int[];
  cmts text[];
  problem text;
  at timestamptz := clock_timestamp();
begin
  if not public.is_member() then
    raise exception 'Only league members can vote.';
  end if;
  select * into r from public.site_rounds where id = p_round;
  if not found then
    raise exception 'That round doesn''t exist.';
  end if;
  if public.site_round_phase(p_round) is distinct from 'voting' then
    raise exception 'Voting for this round isn''t open.';
  end if;
  select array_agg(o.submission_id) into mine from public.site_submission_owners o
   where o.round_id = p_round and o.user_id = uid;
  if mine is null then
    raise exception 'Only players with a track in this round can vote.';
  end if;
  if jsonb_typeof(p_ballot) is distinct from 'array' or jsonb_array_length(p_ballot) > 150 then
    raise exception 'The ballot doesn''t add up. Reload the page and try again.';
  end if;

  select coalesce(array_agg((e->>'submission')::uuid), '{}'),
         coalesce(array_agg((e->>'points')::int), '{}'),
         coalesce(array_agg(coalesce(btrim(e->>'comment'), '')), '{}')
    into sids, pts, cmts
    from jsonb_array_elements(p_ballot) e;

  if exists (select 1 from unnest(sids) s
              where s is null or not exists (select 1 from public.site_submissions x
                                              where x.id = s and x.round_id = p_round))
     or (select count(distinct s) from unnest(sids) s) <> cardinality(sids) then
    raise exception 'The ballot doesn''t add up. Reload the page and try again.';
  end if;
  if exists (select 1 from unnest(cmts) c where char_length(c) > 2000) then
    raise exception 'A comment can be at most 2000 characters.';
  end if;

  problem := public.draft_problem(r.point_budget, r.max_per_track, r.downvotes, r.max_down_per_track, pts,
                                  array(select s = any(mine) from unnest(sids) s));
  if problem is not null then
    raise exception '%', problem;
  end if;

  insert into public.site_ballot_drafts (round_id, user_id, ballot, saved_at)
  values (p_round, uid,
          (select coalesce(jsonb_agg(jsonb_build_object('submission', t.sid, 'points', t.p, 'comment', t.c)), '[]'::jsonb)
             from unnest(sids, pts, cmts) as t(sid, p, c)
            where t.p <> 0 or t.c <> ''),
          at)
  on conflict (round_id, user_id) do update set ballot = excluded.ballot, saved_at = excluded.saved_at;
  return at;
end;
$$;

-- The caller's own draft for a round, while its voting is open: no row
-- when there's none.
create or replace function public.my_ballot_draft(p_round uuid)
returns table (ballot jsonb, saved_at timestamptz)
language sql stable security definer set search_path = public as $$
  select d.ballot, d.saved_at
    from public.site_ballot_drafts d
   where d.round_id = p_round and d.user_id = auth.uid() and public.is_member()
     and public.site_round_phase(p_round) = 'voting';
$$;

revoke all on function public.draft_problem(int, int, int, int, int[], boolean[]) from public, anon, authenticated;
revoke all on function public.save_ballot_draft(uuid, jsonb) from public, anon;
grant execute on function public.save_ballot_draft(uuid, jsonb) to authenticated;
revoke all on function public.my_ballot_draft(uuid) from public, anon;
grant execute on function public.my_ballot_draft(uuid) to authenticated;

-- ---------------------------------------------------------------- demo ballots
-- supabase/migrations/2026-10-27_demo_ballots.sql adds the same to the live
-- project. README, Round demo.

create table if not exists public.site_demo_ballots (
  user_id        uuid primary key references auth.users (id) on delete cascade,
  source_round   uuid not null references public.site_rounds (id) on delete cascade,
  draft          jsonb not null default '[]'::jsonb,
  draft_saved_at timestamptz,
  ballot         jsonb not null default '[]'::jsonb,   -- the practice ballot "submitted"
  check (jsonb_typeof(draft) = 'array' and jsonb_array_length(draft) <= 150),
  check (jsonb_typeof(ballot) = 'array' and jsonb_array_length(ballot) <= 150)
);

alter table public.site_demo_ballots enable row level security;
revoke all on table public.site_demo_ballots from anon, authenticated;

-- What's wrong with a practice ballot or draft, or null: an array of at
-- most 150 tracks of the round, each once, with whole points and a comment
-- of at most 2000 characters. The page holds the voting rules; this keeps
-- the row to what the demo can make. Stable, not pure: it reads the round.
create or replace function public.demo_ballot_problem(p_round uuid, p_ballot jsonb)
returns text language sql stable security definer set search_path = public as $$
  select case
    when jsonb_typeof(p_ballot) is distinct from 'array' or jsonb_array_length(p_ballot) > 150
      then 'The ballot doesn''t add up. Reload the page and try again.'
    when exists (select 1 from jsonb_array_elements(p_ballot) e
                  where jsonb_typeof(e) <> 'object'
                     or jsonb_typeof(e->'points') is distinct from 'number'
                     -- a case, so the cast only ever sees a number
                     or case when jsonb_typeof(e->'points') = 'number'
                             then (e->>'points')::numeric not between -100 and 100
                                  or (e->>'points')::numeric <> trunc((e->>'points')::numeric) end
                     or not exists (select 1 from public.site_submissions s
                                     where s.round_id = p_round and s.id::text = e->>'submission'))
      then 'The ballot doesn''t add up. Reload the page and try again.'
    when (select count(distinct e->>'submission') from jsonb_array_elements(p_ballot) e) <> jsonb_array_length(p_ballot)
      then 'The ballot doesn''t add up. Reload the page and try again.'
    when exists (select 1 from jsonb_array_elements(p_ballot) e where char_length(coalesce(e->>'comment', '')) > 2000)
      then 'A comment can be at most 2000 characters.'
  end;
$$;

-- Saves the caller's practice draft, or their practice ballot when
-- p_submit, for the round the demo copies; a different round than the one
-- kept starts afresh. Returns when it was saved.
create or replace function public.save_demo_ballot(p_round uuid, p_ballot jsonb, p_submit boolean)
returns timestamptz language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  problem text;
  clean jsonb;
  at timestamptz := clock_timestamp();
begin
  if not public.is_member() then
    raise exception 'Only league members can vote.';
  end if;
  if not exists (select 1 from public.site_rounds where id = p_round) then
    raise exception 'That round doesn''t exist.';
  end if;
  problem := public.demo_ballot_problem(p_round, p_ballot);
  if problem is not null then
    raise exception '%', problem;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('submission', e->>'submission', 'points', (e->>'points')::int,
                                               'comment', btrim(coalesce(e->>'comment', '')))), '[]'::jsonb)
    into clean
    from jsonb_array_elements(p_ballot) e;

  insert into public.site_demo_ballots (user_id, source_round) values (uid, p_round)
  on conflict (user_id) do nothing;
  update public.site_demo_ballots
     set draft = case when source_round = p_round then draft else '[]'::jsonb end,
         ballot = case when source_round = p_round then ballot else '[]'::jsonb end,
         draft_saved_at = case when source_round = p_round then draft_saved_at end,
         source_round = p_round
   where user_id = uid;
  if p_submit then
    update public.site_demo_ballots set ballot = clean, draft = clean, draft_saved_at = at where user_id = uid;
  else
    update public.site_demo_ballots set draft = clean, draft_saved_at = at where user_id = uid;
  end if;
  return at;
end;
$$;

-- The caller's practice draft and ballot for the round the demo copies:
-- no row when there's none.
create or replace function public.my_demo_ballot(p_round uuid)
returns table (draft jsonb, draft_saved_at timestamptz, ballot jsonb)
language sql stable security definer set search_path = public as $$
  select d.draft, d.draft_saved_at, d.ballot
    from public.site_demo_ballots d
   where d.user_id = auth.uid() and d.source_round = p_round and public.is_member();
$$;

revoke all on function public.demo_ballot_problem(uuid, jsonb) from public, anon, authenticated;
revoke all on function public.save_demo_ballot(uuid, jsonb, boolean) from public, anon;
grant execute on function public.save_demo_ballot(uuid, jsonb, boolean) to authenticated;
revoke all on function public.my_demo_ballot(uuid) from public, anon;
grant execute on function public.my_demo_ballot(uuid) to authenticated;

-- ---------------------------------------------------------------- voters' lounge
-- supabase/migrations/2026-10-28_voters_lounge.sql adds the same to the live
-- project. README, Voters' lounge.

create table if not exists public.site_lounge_aliases (
  round_id  uuid not null references public.site_rounds (id) on delete cascade,
  practice  boolean not null,
  user_id   uuid not null references auth.users (id) on delete cascade,
  alias     smallint not null check (alias >= 0),
  primary key (round_id, practice, user_id),
  unique (round_id, practice, alias)
);

create table if not exists public.site_lounge_messages (
  id          bigint generated always as identity primary key,
  round_id    uuid not null references public.site_rounds (id) on delete cascade,
  practice    boolean not null,
  user_id     uuid not null references auth.users (id) on delete cascade,
  body        text not null check (char_length(body) between 1 and 280),
  created_at  timestamptz not null default now(),
  removed_at  timestamptz                   -- taken down by the admin; still counts toward the limit
);
create index if not exists site_lounge_messages_room on public.site_lounge_messages (round_id, practice, created_at);
create index if not exists site_lounge_messages_writer on public.site_lounge_messages (round_id, practice, user_id, created_at desc);

create table if not exists public.site_lounge_reactions (
  message_id  bigint not null references public.site_lounge_messages (id) on delete cascade,
  user_id     uuid not null references auth.users (id) on delete cascade,
  reaction    text not null check (reaction in ('fire', 'laugh', 'hundred', 'eyes', 'heart', 'grimace')),
  primary key (message_id, user_id, reaction)
);

alter table public.site_lounge_aliases enable row level security;
alter table public.site_lounge_messages enable row level security;
alter table public.site_lounge_reactions enable row level security;
revoke all on table public.site_lounge_aliases from anon, authenticated;
revoke all on table public.site_lounge_messages from anon, authenticated;
revoke all on table public.site_lounge_reactions from anon, authenticated;

-- An alias's name: an instrument, and a number after the 48th.
create or replace function public.lounge_alias_name(p_alias int)
returns text language sql immutable set search_path = public as $$
  select (array['Kazoo', 'Theremin', 'Cowbell', 'Banjo', 'Ukulele', 'Tuba', 'Oboe', 'Bassoon',
                'Harmonica', 'Glockenspiel', 'Accordion', 'Bagpipes', 'Didgeridoo', 'Mandolin', 'Sitar', 'Marimba',
                'Xylophone', 'Tambourine', 'Triangle', 'Bongo', 'Cello', 'Viola', 'Harp', 'Piccolo',
                'Clarinet', 'Trombone', 'Sousaphone', 'Synth', 'Keytar', 'Melodica', 'Ocarina', 'Recorder',
                'Vibraphone', 'Timpani', 'Castanets', 'Maracas', 'Washboard', 'Fiddle', 'Lute', 'Zither',
                'Dulcimer', 'Bouzouki', 'Steel Drum', 'Conga', 'Cajon', 'Flugelhorn', 'Euphonium', 'Harpsichord'])[p_alias % 48 + 1]
         || case when p_alias >= 48 then ' ' || (p_alias / 48 + 1)::text else '' end;
$$;

-- Where the caller stands in a lounge: the round's phase ('voting',
-- 'finished', or 'closed' for anything else), how many have voted, whether
-- the caller has (is_in), and whether they could have (a track in the
-- round; anyone, in the practice lounge).
create or replace function public.lounge_state(p_round uuid, p_practice boolean)
returns table (phase text, voters int, is_in boolean, eligible boolean, needed int)
language sql stable security definer set search_path = public as $$
  select
    case when p_practice then 'voting'
         when not r.votes_on_site then 'closed'
         else coalesce(nullif(public.site_round_phase(r.id), 'submitting'), 'closed') end,
    case when p_practice
         then (select count(*)::int from public.site_demo_ballots d
                where d.source_round = r.id and jsonb_array_length(d.ballot) > 0)
         else (select count(distinct v.user_id)::int from public.site_votes v where v.round_id = r.id) end,
    case when p_practice
         then exists (select 1 from public.site_demo_ballots d
                       where d.user_id = auth.uid() and d.source_round = r.id and jsonb_array_length(d.ballot) > 0)
         else exists (select 1 from public.site_votes v where v.round_id = r.id and v.user_id = auth.uid()) end,
    case when p_practice then public.is_member()
         else exists (select 1 from public.site_submission_owners o where o.round_id = r.id and o.user_id = auth.uid()) end,
    case when p_practice then 1 else 3 end
    from public.site_rounds r
   where r.id = p_round and public.is_member();
$$;

-- Whether the caller may read, and write (post or react), in a lounge:
-- read and write while voting is open, once they've voted and enough have;
-- read only, every member, once voting has closed (not the practice one).
create or replace function public.lounge_can(p_round uuid, p_practice boolean, p_write boolean)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((
    select (s.phase = 'voting' and s.is_in and s.voters >= s.needed)
        or (not p_write and not p_practice and s.phase = 'finished')
      from public.lounge_state(p_round, p_practice) s), false);
$$;

-- The caller's alias in a lounge, given at random from the ones still free
-- the first time it's asked for.
create or replace function public.lounge_alias(p_round uuid, p_practice boolean)
returns text language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  got int;
  tries int := 0;
begin
  select a.alias into got from public.site_lounge_aliases a
   where a.round_id = p_round and a.practice = p_practice and a.user_id = uid;
  while got is null and tries < 5 loop
    tries := tries + 1;
    begin
      insert into public.site_lounge_aliases (round_id, practice, user_id, alias)
      select p_round, p_practice, uid,
             coalesce((select i from generate_series(0, 47) i
                        where i not in (select a.alias from public.site_lounge_aliases a
                                         where a.round_id = p_round and a.practice = p_practice)
                        order by random() limit 1),
                      (select max(a.alias) + 1 from public.site_lounge_aliases a
                        where a.round_id = p_round and a.practice = p_practice))
      returning alias into got;
    exception when unique_violation then
      -- someone took the same one at the same moment, or it's ours already
      select a.alias into got from public.site_lounge_aliases a
       where a.round_id = p_round and a.practice = p_practice and a.user_id = uid;
    end;
  end loop;
  return public.lounge_alias_name(got);
end;
$$;

-- How long between one person's messages.
create or replace function public.lounge_gap(p_practice boolean)
returns interval language sql immutable set search_path = public as $$
  select case when p_practice then interval '10 minutes' else interval '24 hours' end;
$$;

-- Everything the page needs to draw the lounge's door, or the lounge.
create or replace function public.lounge_status(p_round uuid, p_practice boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  s record;
  open boolean;
  last_at timestamptz;
begin
  select * into s from public.lounge_state(p_round, p_practice);
  if not found then
    return null;
  end if;
  open := s.phase = 'voting' and s.is_in and s.voters >= s.needed;
  select max(m.created_at) into last_at from public.site_lounge_messages m
   where m.round_id = p_round and m.practice = p_practice and m.user_id = auth.uid();
  return jsonb_build_object(
    'phase', s.phase, 'voters', s.voters, 'needed', s.needed, 'in', s.is_in, 'eligible', s.eligible,
    'open', open,
    'alias', case when open then public.lounge_alias(p_round, p_practice) end,
    'next_post_at', case when last_at is not null and last_at + public.lounge_gap(p_practice) > now()
                         then last_at + public.lounge_gap(p_practice) end,
    'gap_minutes', extract(epoch from public.lounge_gap(p_practice))::int / 60,
    'messages', (select count(*) from public.site_lounge_messages m
                  where m.round_id = p_round and m.practice = p_practice and m.removed_at is null));
end;
$$;

-- The lounge's messages, oldest first, for a caller who may read it: each
-- with its alias, never its writer; whether it's the caller's own; and its
-- reactions. A removed one keeps its place, without its words.
create or replace function public.lounge_messages(p_round uuid, p_practice boolean)
returns table (id bigint, alias text, body text, created_at timestamptz, mine boolean, removed boolean,
               reactions jsonb, my_reactions text[])
language sql stable security definer set search_path = public as $$
  select m.id, public.lounge_alias_name(a.alias),
         case when m.removed_at is null then m.body end,
         m.created_at, m.user_id = auth.uid(), m.removed_at is not null,
         coalesce((select jsonb_object_agg(t.reaction, t.n)
                     from (select x.reaction, count(*) as n from public.site_lounge_reactions x
                            where x.message_id = m.id group by x.reaction) t), '{}'::jsonb),
         coalesce((select array_agg(x.reaction order by x.reaction) from public.site_lounge_reactions x
                    where x.message_id = m.id and x.user_id = auth.uid()), '{}')
    from public.site_lounge_messages m
    left join public.site_lounge_aliases a
      on a.round_id = m.round_id and a.practice = m.practice and a.user_id = m.user_id
   where m.round_id = p_round and m.practice = p_practice
     and public.lounge_can(p_round, p_practice, false)
   order by m.created_at, m.id;
$$;

-- Sends a message: 1 to 280 characters, one every 24 hours (10 minutes in
-- the practice lounge), a removed one included. Returns when the next can go.
create or replace function public.lounge_post(p_round uuid, p_practice boolean, p_body text)
returns timestamptz language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  body text := btrim(coalesce(p_body, ''));
  last_at timestamptz;
  at timestamptz := now();
begin
  if not public.lounge_can(p_round, p_practice, true) then
    raise exception 'The lounge is only open to people who have voted, while voting is open.';
  end if;
  if char_length(body) = 0 then
    raise exception 'Write something first.';
  end if;
  if char_length(body) > 280 then
    raise exception 'A message can be at most 280 characters.';
  end if;
  -- one at a time per writer, so two taps can't both get in
  perform pg_advisory_xact_lock(hashtext('lounge:' || p_round::text || ':' || p_practice::text || ':' || uid::text));
  select max(m.created_at) into last_at from public.site_lounge_messages m
   where m.round_id = p_round and m.practice = p_practice and m.user_id = uid;
  if last_at is not null and last_at + public.lounge_gap(p_practice) > at then
    raise exception 'One message every %. The lounge shows when your next one can go.',
      case when p_practice then '10 minutes' else '24 hours' end;
  end if;
  perform public.lounge_alias(p_round, p_practice);
  insert into public.site_lounge_messages (round_id, practice, user_id, body, created_at)
  values (p_round, p_practice, uid, body, at);
  return at + public.lounge_gap(p_practice);
end;
$$;

-- A reaction on a message, or taking it back: anyone who may write in its
-- lounge, as often as they like.
create or replace function public.lounge_react(p_message bigint, p_reaction text, p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
declare
  m public.site_lounge_messages%rowtype;
begin
  select * into m from public.site_lounge_messages where id = p_message;
  if not found or m.removed_at is not null then
    raise exception 'That message isn''t there any more.';
  end if;
  if not public.lounge_can(m.round_id, m.practice, true) then
    raise exception 'The lounge is only open to people who have voted, while voting is open.';
  end if;
  if p_reaction not in ('fire', 'laugh', 'hundred', 'eyes', 'heart', 'grimace') then
    raise exception 'That reaction isn''t one of the six.';
  end if;
  if p_on then
    insert into public.site_lounge_reactions (message_id, user_id, reaction)
    values (p_message, auth.uid(), p_reaction) on conflict do nothing;
  else
    delete from public.site_lounge_reactions
     where message_id = p_message and user_id = auth.uid() and reaction = p_reaction;
  end if;
end;
$$;

-- The admin takes a message down, without learning who wrote it.
create or replace function public.lounge_remove(p_message bigint)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then
    raise exception 'Only the admin can remove a message.';
  end if;
  update public.site_lounge_messages set removed_at = now() where id = p_message and removed_at is null;
end;
$$;

revoke all on function public.lounge_alias_name(int) from public, anon, authenticated;
revoke all on function public.lounge_state(uuid, boolean) from public, anon, authenticated;
revoke all on function public.lounge_can(uuid, boolean, boolean) from public, anon, authenticated;
revoke all on function public.lounge_alias(uuid, boolean) from public, anon, authenticated;
revoke all on function public.lounge_gap(boolean) from public, anon, authenticated;
revoke all on function public.lounge_status(uuid, boolean) from public, anon;
grant execute on function public.lounge_status(uuid, boolean) to authenticated;
revoke all on function public.lounge_messages(uuid, boolean) from public, anon;
grant execute on function public.lounge_messages(uuid, boolean) to authenticated;
revoke all on function public.lounge_post(uuid, boolean, text) from public, anon;
grant execute on function public.lounge_post(uuid, boolean, text) to authenticated;
revoke all on function public.lounge_react(bigint, text, boolean) from public, anon;
grant execute on function public.lounge_react(bigint, text, boolean) to authenticated;
revoke all on function public.lounge_remove(bigint) from public, anon;
grant execute on function public.lounge_remove(bigint) to authenticated;

-- DJs, Spectators and prompters (README, DJs and Spectators). The same as
-- supabase/migrations/2026-10-29_season_roles.sql, which adds it to the
-- live project.

-- ---------------------------------------------------------------- DJs and Spectators

alter table public.site_season_players
  add column if not exists role text not null default 'dj' check (role in ('dj', 'spectator'));

-- A round's own roles, where they differ from the season's.
create table if not exists public.site_round_roles (
  round_id      uuid not null references public.site_rounds (id) on delete cascade,
  competitor_id text not null references public.players (competitor_id),
  role          text not null check (role in ('dj', 'spectator')),
  primary key (round_id, competitor_id)
);

-- Who wrote a round's prompt.
create table if not exists public.site_round_prompters (
  round_id      uuid not null references public.site_rounds (id) on delete cascade,
  competitor_id text not null references public.players (competitor_id),
  primary key (round_id, competitor_id)
);

-- Members read both, as they read who's playing a season; only the
-- functions below write them.
alter table public.site_round_roles     enable row level security;
alter table public.site_round_prompters enable row level security;
drop policy if exists "members read site round roles" on public.site_round_roles;
create policy "members read site round roles" on public.site_round_roles
  for select to authenticated using (public.is_member());
drop policy if exists "members read site round prompters" on public.site_round_prompters;
create policy "members read site round prompters" on public.site_round_prompters
  for select to authenticated using (public.is_member());
revoke all on table public.site_round_roles from anon, authenticated;
revoke all on table public.site_round_prompters from anon, authenticated;
grant select on table public.site_round_roles to authenticated;
grant select on table public.site_round_prompters to authenticated;

-- A player's role in a round: 'dj' or 'spectator', or null when they aren't
-- playing its season. 'dj' for everyone in a round outside a season set up
-- on the site, as before roles.
create or replace function public.site_round_role(p_round uuid, p_competitor text)
returns text language sql stable security definer set search_path = public as $$
  select case
    when not exists (select 1 from public.site_rounds r join public.site_seasons s on s.key = r.season_key
                      where r.id = p_round) then 'dj'
    else (select coalesce(x.role, p.role)
            from public.site_rounds r
            join public.site_season_players p on p.season_key = r.season_key and p.competitor_id = p_competitor
            left join public.site_round_roles x on x.round_id = r.id and x.competitor_id = p_competitor
           where r.id = p_round) end;
$$;

-- The same, for a signed-in account.
create or replace function public.site_user_role(p_round uuid, p_user uuid)
returns text language sql stable security definer set search_path = public as $$
  select public.site_round_role(p_round, (select m.competitor_id from public.members m where m.user_id = p_user));
$$;

-- How many DJs a round has: a round needs 2, or nobody could vote.
create or replace function public.site_round_dj_count(p_round uuid)
returns int language sql stable security definer set search_path = public as $$
  select count(*)::int
    from public.site_rounds r
    join public.site_season_players p on p.season_key = r.season_key
   where r.id = p_round and public.site_round_role(r.id, p.competitor_id) = 'dj';
$$;

-- Everyone playing a round and their role in it, and whether they've
-- joined the site. Empty for a round outside a season set up on the site.
create or replace function public.site_round_roster(p_round uuid)
returns table (competitor_id text, role text, joined boolean)
language sql stable security definer set search_path = public as $$
  select p.competitor_id, coalesce(x.role, p.role),
         exists (select 1 from public.members m where m.competitor_id = p.competitor_id)
    from public.site_rounds r
    join public.site_season_players p on p.season_key = r.season_key
    left join public.site_round_roles x on x.round_id = r.id and x.competitor_id = p.competitor_id
   where r.id = p_round and public.is_member()
   order by p.competitor_id;
$$;

-- Sets a round's roles and its prompters, without asking who may: the
-- functions below ask. p_roles is every player's role for the round
-- ({competitor id: 'dj' | 'spectator'}), and only the ones that differ from
-- the season are kept, so a later change to the season still reaches the
-- rest. p_prompters is a list of member ids. Either one null leaves that
-- part as it is.
create or replace function public.site_round_people_apply(p_round uuid, p_roles jsonb, p_prompters jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  r public.site_rounds%rowtype;
  who text;
begin
  select * into r from public.site_rounds where id = p_round;
  if not found then
    raise exception 'That round doesn''t exist.';
  end if;
  if p_roles is not null then
    if jsonb_typeof(p_roles) is distinct from 'object'
       or exists (select 1 from jsonb_each(p_roles) e
                   where jsonb_typeof(e.value) is distinct from 'string' or e.value #>> '{}' not in ('dj', 'spectator')) then
      raise exception 'The roles don''t add up. Reload the page and try again.';
    end if;
    if exists (select 1 from jsonb_object_keys(p_roles) k
                where not exists (select 1 from public.site_season_players p
                                   where p.season_key = r.season_key and p.competitor_id = k)) then
      raise exception 'Only players in this season can have a role in its rounds.';
    end if;
    select pl.name into who
      from jsonb_each_text(p_roles) e
      join public.members m on m.competitor_id = e.key
      join public.players pl on pl.competitor_id = e.key
     where e.value = 'spectator'
       and exists (select 1 from public.site_submission_owners o where o.round_id = p_round and o.user_id = m.user_id)
     limit 1;
    if who is not null then
      raise exception '% has already sent a track to this round, so stays a DJ in it.', who;
    end if;
    delete from public.site_round_roles where round_id = p_round;
    insert into public.site_round_roles (round_id, competitor_id, role)
    select p_round, e.key, e.value
      from jsonb_each_text(p_roles) e
      join public.site_season_players p on p.season_key = r.season_key and p.competitor_id = e.key
     where e.value <> p.role;
    if public.site_round_dj_count(p_round) < 2 then
      raise exception '"%" needs at least 2 DJs.', r.name;
    end if;
  end if;
  if p_prompters is not null then
    if jsonb_typeof(p_prompters) is distinct from 'array' or jsonb_array_length(p_prompters) > 10
       or exists (select 1 from jsonb_array_elements(p_prompters) e where jsonb_typeof(e) is distinct from 'string') then
      raise exception 'The prompters don''t add up. Reload the page and try again.';
    end if;
    if exists (select 1 from jsonb_array_elements_text(p_prompters) x
                where not exists (select 1 from public.members m where m.competitor_id = x)) then
      raise exception 'A prompter has to be a member who has joined the site.';
    end if;
    delete from public.site_round_prompters where round_id = p_round;
    insert into public.site_round_prompters (round_id, competitor_id)
    select distinct p_round, x from jsonb_array_elements_text(p_prompters) x;
  end if;
end;
$$;

-- A round's roles and prompters, from the Commissioner page. Roles can
-- change while the round still takes tracks; who wrote the prompt, any
-- time.
create or replace function public.set_site_round_people(p_round uuid, p_roles jsonb, p_prompters jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can change a round.';
  end if;
  if not exists (select 1 from public.site_rounds r join public.site_seasons s on s.key = r.season_key
                  where r.id = p_round) then
    raise exception 'Only a round in a season set up on the site has DJs, Spectators and prompters.';
  end if;
  if p_roles is not null and public.site_round_phase(p_round) not in ('upcoming', 'submitting') then
    raise exception 'Roles can change only until submissions close.';
  end if;
  perform public.site_round_people_apply(p_round, p_roles, p_prompters);
end;
$$;

-- Who's playing a season and each one's role, replaced as a whole
-- (p_players: [{id, role}]). A role change reaches the rounds still taking
-- tracks or not open yet, never one whose submissions have closed, and a
-- DJ who has a track in a round stays a DJ in it. A round's own roles stay.
create or replace function public.set_site_season_roster(p_key text, p_players jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  bad text;
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can choose who''s playing.';
  end if;
  if not exists (select 1 from public.site_seasons where key = p_key) then
    raise exception 'That season doesn''t exist.';
  end if;
  if jsonb_typeof(p_players) is distinct from 'array'
     or exists (select 1 from jsonb_array_elements(p_players) e
                 where jsonb_typeof(e) is distinct from 'object' or coalesce(e->>'id', '') = ''
                    or coalesce(e->>'role', '') not in ('dj', 'spectator')) then
    raise exception 'The players don''t add up. Reload the page and try again.';
  end if;
  if (select count(distinct e->>'id') from jsonb_array_elements(p_players) e where e->>'role' = 'dj') < 2 then
    raise exception 'A season needs at least 2 DJs.';
  end if;

  -- what a round has already settled keeps its role: rounds whose
  -- submissions have closed, and a DJ with a track in an open one
  insert into public.site_round_roles (round_id, competitor_id, role)
  select r.id, p.competitor_id, p.role
    from public.site_rounds r
    join public.site_season_players p on p.season_key = r.season_key
    join jsonb_array_elements(p_players) e on e->>'id' = p.competitor_id and e->>'role' <> p.role
   where r.season_key = p_key
     and (public.site_round_phase(r.id) not in ('upcoming', 'submitting')
          or exists (select 1 from public.site_submission_owners o join public.members m on m.user_id = o.user_id
                      where o.round_id = r.id and m.competitor_id = p.competitor_id))
  on conflict (round_id, competitor_id) do nothing;

  delete from public.site_season_players
   where season_key = p_key and competitor_id not in (select e->>'id' from jsonb_array_elements(p_players) e);
  insert into public.site_season_players (season_key, competitor_id, role)
  select distinct on (e->>'id') p_key, e->>'id', e->>'role' from jsonb_array_elements(p_players) e
  on conflict (season_key, competitor_id) do update set role = excluded.role;
  -- a round's own role that now matches the season's is no longer different
  delete from public.site_round_roles x
   using public.site_rounds r, public.site_season_players p
   where x.round_id = r.id and r.season_key = p_key and public.site_round_phase(r.id) in ('upcoming', 'submitting')
     and p.season_key = p_key and p.competitor_id = x.competitor_id and p.role = x.role;

  select r.name into bad from public.site_rounds r
   where r.season_key = p_key and public.site_round_phase(r.id) in ('upcoming', 'submitting')
     and public.site_round_dj_count(r.id) < 2
   order by r.opens_at limit 1;
  if bad is not null then
    raise exception '"%" would have fewer than 2 DJs. Change its roles first.', bad;
  end if;
end;
$$;

-- A Spectator never sends a track: the one door every submission goes
-- through (submit_track, and submit_described through it).
create or replace function public.site_owner_is_dj()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if public.site_user_role(new.round_id, new.user_id) = 'spectator' then
    raise exception 'You''re a Spectator this round: you vote on the tracks, but don''t send one.';
  end if;
  return new;
end;
$$;
drop trigger if exists site_owner_is_dj on public.site_submission_owners;
create trigger site_owner_is_dj before insert on public.site_submission_owners
  for each row execute function public.site_owner_is_dj();

-- Sets up a season, as before, and now: each player can be a DJ or a
-- Spectator (players: [{id, role}], or plain ids for DJs), and each round
-- can carry its own roles and its prompters ({roles, prompters}).
create or replace function public.create_site_season(p jsonb)
returns text language plpgsql security definer set search_path = public as $$
declare
  k text := p->>'key';
  s public.site_seasons%rowtype;
  first_close timestamptz;
  item jsonb;
  opens timestamptz;
  closes timestamptz;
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
    if n = 1 then
      closes := first_close;
      opens := greatest(now(), public.site_add_days(closes, -s.submit_days));
    else
      opens := public.site_add_days(closes, s.vote_days);
      closes := public.site_add_days(opens, s.submit_days);
    end if;
    insert into public.site_rounds (season_key, name, prompt, opens_at, closes_at, votes_on_site, voting_closes_at,
                                    point_budget, max_per_track, nonvoters_keep_points,
                                    songs_per_round, downvotes, max_down_per_track, services, repeat_rule)
    values (k, btrim(coalesce(item->>'name', '')), btrim(coalesce(item->>'prompt', '')), opens, closes, true,
            public.site_add_days(closes, s.vote_days), s.point_budget, s.max_per_track, s.nonvoters_keep_points,
            s.songs_per_round, s.downvotes, s.max_down_per_track, s.services, s.repeat_rule)
    returning id into rid;
    perform public.site_round_people_apply(rid, item->'roles', item->'prompters');
  end loop;
  return k;
end;
$$;

-- The caller's ballot, as before, and now: a Spectator votes too, with no
-- track of their own.
create or replace function public.cast_ballot(p_round uuid, p_ballot jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  r public.site_rounds%rowtype;
  mine uuid[];
  sids uuid[];
  pts int[];
  cmts text[];
  problem text;
begin
  if not public.is_member() then
    raise exception 'Only league members can vote.';
  end if;
  select * into r from public.site_rounds where id = p_round;
  if not found then
    raise exception 'That round doesn''t exist.';
  end if;
  if public.site_round_phase(p_round) <> 'voting' then
    raise exception 'Voting for this round isn''t open.';
  end if;
  select array_agg(o.submission_id) into mine from public.site_submission_owners o
   where o.round_id = p_round and o.user_id = uid;
  if mine is null and public.site_user_role(p_round, uid) is distinct from 'spectator' then
    raise exception 'Only players with a track in this round, and its Spectators, can vote.';
  end if;
  mine := coalesce(mine, '{}');
  if jsonb_typeof(p_ballot) is distinct from 'array' or jsonb_array_length(p_ballot) > 150 then
    raise exception 'The ballot doesn''t add up. Reload the page and try again.';
  end if;

  select coalesce(array_agg((e->>'submission')::uuid), '{}'),
         coalesce(array_agg((e->>'points')::int), '{}'),
         coalesce(array_agg(coalesce(btrim(e->>'comment'), '')), '{}')
    into sids, pts, cmts
    from jsonb_array_elements(p_ballot) e;

  if exists (select 1 from unnest(sids) s
              where s is null or not exists (select 1 from public.site_submissions x
                                              where x.id = s and x.round_id = p_round))
     or (select count(distinct s) from unnest(sids) s) <> cardinality(sids) then
    raise exception 'The ballot doesn''t add up. Reload the page and try again.';
  end if;
  if exists (select 1 from unnest(cmts) c where char_length(c) > 2000) then
    raise exception 'A comment can be at most 2000 characters.';
  end if;

  problem := public.ballot_problem(r.point_budget, r.max_per_track, r.downvotes, r.max_down_per_track, pts,
                                   array(select s = any(mine) from unnest(sids) s));
  if problem is not null then
    raise exception '%', problem;
  end if;

  delete from public.site_votes where round_id = p_round and user_id = uid;
  insert into public.site_votes (round_id, submission_id, user_id, points, comment)
  select p_round, t.sid, uid, t.p, t.c
    from unnest(sids, pts, cmts) as t(sid, p, c)
   where t.p <> 0 or t.c <> '';
  perform public.site_round_finish_early(p_round);
end;
$$;

-- Saves the caller's draft, as before, and now a Spectator's too.
create or replace function public.save_ballot_draft(p_round uuid, p_ballot jsonb)
returns timestamptz language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  r public.site_rounds%rowtype;
  mine uuid[];
  sids uuid[];
  pts int[];
  cmts text[];
  problem text;
  at timestamptz := clock_timestamp();
begin
  if not public.is_member() then
    raise exception 'Only league members can vote.';
  end if;
  select * into r from public.site_rounds where id = p_round;
  if not found then
    raise exception 'That round doesn''t exist.';
  end if;
  if public.site_round_phase(p_round) is distinct from 'voting' then
    raise exception 'Voting for this round isn''t open.';
  end if;
  select array_agg(o.submission_id) into mine from public.site_submission_owners o
   where o.round_id = p_round and o.user_id = uid;
  if mine is null and public.site_user_role(p_round, uid) is distinct from 'spectator' then
    raise exception 'Only players with a track in this round, and its Spectators, can vote.';
  end if;
  mine := coalesce(mine, '{}');
  if jsonb_typeof(p_ballot) is distinct from 'array' or jsonb_array_length(p_ballot) > 150 then
    raise exception 'The ballot doesn''t add up. Reload the page and try again.';
  end if;

  select coalesce(array_agg((e->>'submission')::uuid), '{}'),
         coalesce(array_agg((e->>'points')::int), '{}'),
         coalesce(array_agg(coalesce(btrim(e->>'comment'), '')), '{}')
    into sids, pts, cmts
    from jsonb_array_elements(p_ballot) e;

  if exists (select 1 from unnest(sids) s
              where s is null or not exists (select 1 from public.site_submissions x
                                              where x.id = s and x.round_id = p_round))
     or (select count(distinct s) from unnest(sids) s) <> cardinality(sids) then
    raise exception 'The ballot doesn''t add up. Reload the page and try again.';
  end if;
  if exists (select 1 from unnest(cmts) c where char_length(c) > 2000) then
    raise exception 'A comment can be at most 2000 characters.';
  end if;

  problem := public.draft_problem(r.point_budget, r.max_per_track, r.downvotes, r.max_down_per_track, pts,
                                  array(select s = any(mine) from unnest(sids) s));
  if problem is not null then
    raise exception '%', problem;
  end if;

  insert into public.site_ballot_drafts (round_id, user_id, ballot, saved_at)
  values (p_round, uid,
          (select coalesce(jsonb_agg(jsonb_build_object('submission', t.sid, 'points', t.p, 'comment', t.c)), '[]'::jsonb)
             from unnest(sids, pts, cmts) as t(sid, p, c)
            where t.p <> 0 or t.c <> ''),
          at)
  on conflict (round_id, user_id) do update set ballot = excluded.ballot, saved_at = excluded.saved_at;
  return at;
end;
$$;

-- Accelerated and Speedy, as before, and now: submissions close once every
-- DJ who has joined the site has all of the round's songs in, and voting
-- once every DJ with a track and every Spectator who has joined has voted.
create or replace function public.site_round_finish_early(p_round uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  r public.site_rounds%rowtype;
  s public.site_seasons%rowtype;
  saved interval;
begin
  select * into r from public.site_rounds where id = p_round for update;
  select * into s from public.site_seasons where key = r.season_key;
  if not found or s.timing = 'steady' then return; end if;
  if public.site_round_phase(p_round) = 'submitting' then
    if not exists (select 1 from public.site_season_players p join public.members m on m.competitor_id = p.competitor_id
                    where p.season_key = s.key and public.site_round_role(p_round, p.competitor_id) = 'dj')
       or exists (select 1 from public.site_season_players p join public.members m on m.competitor_id = p.competitor_id
                   where p.season_key = s.key and public.site_round_role(p_round, p.competitor_id) = 'dj'
                     and (select count(*) from public.site_submission_owners o
                           where o.round_id = p_round and o.user_id = m.user_id) < r.songs_per_round) then
      return;
    end if;
    saved := r.closes_at - now();
    update public.site_rounds set closed_at = now() where id = p_round;
    if s.timing = 'speedy' then
      -- voting keeps its full length, so its deadline must not fall before
      -- the old submission deadline: that deadline becomes now too
      update public.site_rounds set closes_at = now(), voting_closes_at = voting_closes_at - saved where id = p_round;
      perform public.site_season_shift(s.key, saved);
    end if;
  elsif public.site_round_phase(p_round) = 'voting' then
    if exists (select 1 from public.site_submission_owners o
                where o.round_id = p_round
                  and not exists (select 1 from public.site_votes v where v.round_id = p_round and v.user_id = o.user_id))
       or exists (select 1 from public.site_season_players p join public.members m on m.competitor_id = p.competitor_id
                   where p.season_key = s.key and public.site_round_role(p_round, p.competitor_id) = 'spectator'
                     and not exists (select 1 from public.site_votes v where v.round_id = p_round and v.user_id = m.user_id)) then
      return;
    end if;
    saved := r.voting_closes_at - now();
    update public.site_rounds set voting_closed_at = now() where id = p_round;
    if s.timing = 'speedy' then
      perform public.site_season_shift(s.key, saved);
    end if;
  end if;
end;
$$;

-- The reminder finder, as before, and now: "a round is open, send your
-- track" goes to its DJs only, and the voting reminders to its Spectators
-- who haven't voted, as well as to everyone with a track who hasn't.
create or replace function public.reminders_claim(p_channels text[])
returns table (round_id uuid, kind text, user_id uuid, channel text, round_name text,
               closes_at timestamptz, email text, subscriptions jsonb)
language sql security definer set search_path = public as $$
  with rounds as (
    select r.*, public.site_round_phase(r.id) as phase,
           coalesce(r.closed_at, r.closes_at) as voting_opened
      from public.site_rounds r),
  targets as (
    select r.id as round_id, 'round_open'::text as kind, m.user_id
      from rounds r cross join public.members m
     where r.phase = 'submitting' and r.opens_at > now() - interval '6 hours'
       and public.site_round_role(r.id, m.competitor_id) = 'dj'
    union all
    select r.id, 'playlist_ready', m.user_id
      from rounds r cross join public.members m
     where r.playlists_built_at is not null and r.playlists_built_at > now() - interval '12 hours'
    union all
    select r.id, k.kind, w.user_id
      from rounds r
      cross join lateral (
        select t.kind from (values
            ('vote_halfway', r.voting_opened + (r.voting_closes_at - r.voting_opened) / 2),
            ('vote_5h', r.voting_closes_at - interval '5 hours'),
            ('vote_2h', r.voting_closes_at - interval '2 hours'),
            ('vote_1h', r.voting_closes_at - interval '1 hour')) as t(kind, due)
         where t.due <= now() and t.due >= r.voting_opened
         order by t.due desc limit 1) k
      join (select o.round_id, o.user_id from public.site_submission_owners o
            union
            select x.id, m.user_id from public.site_rounds x
              join public.site_season_players p on p.season_key = x.season_key
              join public.members m on m.competitor_id = p.competitor_id
             where public.site_round_role(x.id, p.competitor_id) = 'spectator') w on w.round_id = r.id
     where r.phase = 'voting'
       and not exists (select 1 from public.site_votes v where v.round_id = r.id and v.user_id = w.user_id)),
  -- only the kinds the member wants (all, unless they turned one off)
  chosen as (
    select t.* from targets t
     where coalesce((select case when t.kind = 'round_open' then rs.round_open
                                 when t.kind = 'playlist_ready' then rs.playlist_ready
                                 else rs.voting end
                       from public.reminder_settings rs where rs.user_id = t.user_id), true)),
  wanted as (
    select t.round_id, t.kind, t.user_id, 'push'::text as channel from chosen t
     where 'push' = any(p_channels)
       and exists (select 1 from public.push_subscriptions s where s.user_id = t.user_id)
    union all
    select t.round_id, t.kind, t.user_id, 'email' from chosen t
     where 'email' = any(p_channels)
       and coalesce((select rs.email_on from public.reminder_settings rs where rs.user_id = t.user_id), true)
       and exists (select 1 from auth.users u where u.id = t.user_id and u.email is not null)),
  claimed as (
    insert into public.reminders_sent (round_id, kind, user_id, channel)
    select w.round_id, w.kind, w.user_id, w.channel from wanted w
    on conflict do nothing
    returning reminders_sent.round_id, reminders_sent.kind, reminders_sent.user_id, reminders_sent.channel)
  select c.round_id, c.kind, c.user_id, c.channel, r.name,
         case when c.kind like 'vote%' then r.voting_closes_at else r.closes_at end,
         case when c.channel = 'email' then (select u.email from auth.users u where u.id = c.user_id) end,
         case when c.channel = 'push' then (
           select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth)), '[]'::jsonb)
             from public.push_subscriptions s where s.user_id = c.user_id) end
    from claimed c join public.site_rounds r on r.id = c.round_id;
$$;

-- Where the caller stands in a lounge, as before, and now a Spectator
-- could get in too.
create or replace function public.lounge_state(p_round uuid, p_practice boolean)
returns table (phase text, voters int, is_in boolean, eligible boolean, needed int)
language sql stable security definer set search_path = public as $$
  select
    case when p_practice then 'voting'
         when not r.votes_on_site then 'closed'
         else coalesce(nullif(public.site_round_phase(r.id), 'submitting'), 'closed') end,
    case when p_practice
         then (select count(*)::int from public.site_demo_ballots d
                where d.source_round = r.id and jsonb_array_length(d.ballot) > 0)
         else (select count(distinct v.user_id)::int from public.site_votes v where v.round_id = r.id) end,
    case when p_practice
         then exists (select 1 from public.site_demo_ballots d
                       where d.user_id = auth.uid() and d.source_round = r.id and jsonb_array_length(d.ballot) > 0)
         else exists (select 1 from public.site_votes v where v.round_id = r.id and v.user_id = auth.uid()) end,
    case when p_practice then public.is_member()
         else exists (select 1 from public.site_submission_owners o where o.round_id = r.id and o.user_id = auth.uid())
              or public.site_user_role(r.id, auth.uid()) = 'spectator' end,
    case when p_practice then 1 else 3 end
    from public.site_rounds r
   where r.id = p_round and public.is_member();
$$;

revoke all on function public.site_round_role(uuid, text) from public, anon, authenticated;
revoke all on function public.site_user_role(uuid, uuid) from public, anon, authenticated;
revoke all on function public.site_round_dj_count(uuid) from public, anon, authenticated;
revoke all on function public.site_round_people_apply(uuid, jsonb, jsonb) from public, anon, authenticated;
revoke all on function public.site_owner_is_dj() from public, anon, authenticated;
revoke all on function public.site_round_roster(uuid) from public, anon;
grant execute on function public.site_round_roster(uuid) to authenticated;
revoke all on function public.set_site_round_people(uuid, jsonb, jsonb) from public, anon;
grant execute on function public.set_site_round_people(uuid, jsonb, jsonb) to authenticated;
revoke all on function public.set_site_season_roster(text, jsonb) from public, anon;
grant execute on function public.set_site_season_roster(text, jsonb) to authenticated;

-- Spectators' podium points (README, Spectators' podium points). The same
-- as supabase/migrations/2026-10-29_spectator_points.sql.

-- ---------------------------------------------------------------- Spectators' podium points

-- Finished rounds voted here, for publish.py, as before, and now: each
-- round's Spectators, by player id.
create or replace function public.site_rounds_export()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'rounds', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', r.id, 'season_key', r.season_key, 'name', r.name, 'prompt', r.prompt,
        'created_at', r.opens_at, 'voting_ended_at', coalesce(r.voting_closed_at, r.voting_closes_at),
        'spotify_playlist', r.spotify_playlist, 'point_budget', r.point_budget,
        'nonvoters_keep_points', r.nonvoters_keep_points,
        -- who voted without a track (README, Spectators' podium points)
        'spectators', coalesce((
          select jsonb_agg(p.competitor_id order by p.competitor_id)
            from public.site_season_players p
           where p.season_key = r.season_key
             and public.site_round_role(r.id, p.competitor_id) = 'spectator'), '[]'::jsonb),
        'submissions', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', s.id, 'tag', s.tag, 'platform', s.platform, 'track', s.track,
            'title', s.title, 'artist', s.artist, 'spotify_match', s.spotify_match,
            'position', s.position, 'note', coalesce(n.note, ''), 'submitter', m.competitor_id) order by s.tag)
            from public.site_submissions s
            left join public.site_submission_notes n on n.submission_id = s.id
            left join public.site_submission_owners o on o.submission_id = s.id
            left join public.members m on m.user_id = o.user_id
           where s.round_id = r.id), '[]'::jsonb),
        'votes', coalesce((
          select jsonb_agg(jsonb_build_object(
            'submission', v.submission_id, 'voter', m.competitor_id, 'points', v.points,
            'comment', v.comment, 'cast_at', v.cast_at) order by v.submission_id, m.competitor_id)
            from public.site_votes v
            join public.members m on m.user_id = v.user_id
           where v.round_id = r.id), '[]'::jsonb)
      ) order by r.opens_at, r.created_at)
        from public.site_rounds r
       where r.votes_on_site and public.site_round_phase(r.id) = 'finished'), '[]'::jsonb),
    'players', coalesce((select jsonb_object_agg(p.competitor_id, p.name) from public.players p), '{}'::jsonb),
    'seasons', coalesce((select jsonb_object_agg(s.key, s.name) from public.site_seasons s), '{}'::jsonb));
$$;

-- Hidden prompts and guesses (README, Hidden prompts and guesses). The
-- same as supabase/migrations/2026-10-29_hidden_prompts.sql.

-- ---------------------------------------------------------------- hidden prompts and guesses

-- Whether a round hides its prompt (and name, which is the theme) and who
-- wrote it from its Spectators until voting closes. Set when the round is
-- made or edited, and fixed once its submissions close.
alter table public.site_rounds add column if not exists hide_prompt boolean not null default false;
alter table public.site_rounds add column if not exists hide_prompter boolean not null default false;

create or replace function public.site_rounds_hiding_fixed()
returns trigger language plpgsql set search_path = public as $$
begin
  if (new.hide_prompt, new.hide_prompter) is distinct from (old.hide_prompt, old.hide_prompter)
     and public.site_round_phase(old.id) not in ('upcoming', 'submitting') then
    raise exception 'What a round hides from Spectators can change only until submissions close.';
  end if;
  return new;
end;
$$;
drop trigger if exists site_rounds_hiding_fixed on public.site_rounds;
create trigger site_rounds_hiding_fixed before update on public.site_rounds
  for each row execute function public.site_rounds_hiding_fixed();

-- Whether a round hides its prompt ('prompt') or its prompter ('prompter')
-- from this account right now: a Spectator in it, not the admin or a
-- commissioner (who set it up), until voting closes.
create or replace function public.site_hides_from(p_round uuid, p_user uuid, p_what text)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((
    select (case p_what when 'prompt' then r.hide_prompt when 'prompter' then r.hide_prompter else false end)
           and public.site_round_phase(r.id) <> 'finished'
           and public.site_user_role(r.id, p_user) = 'spectator'
           and not exists (select 1 from public.members m where m.user_id = p_user and m.role in ('commissioner', 'admin'))
      from public.site_rounds r where r.id = p_round), false);
$$;

-- "Round 3": a round's place in its season, for when its name is hidden.
create or replace function public.site_round_public_name(p_round uuid)
returns text language sql stable security definer set search_path = public as $$
  select 'Round ' || (select count(*) from public.site_rounds x
                       where x.season_key = r.season_key and (x.opens_at, x.id) <= (r.opens_at, r.id))
    from public.site_rounds r where r.id = p_round;
$$;

-- Members no longer read a round's name and prompt straight from the
-- table: site_rounds_list() hands them out, hidden where they should be.
-- Every other column stays readable as before. A column added to
-- site_rounds later needs adding here too (tests/test_prompt_guesses.py).
revoke select on table public.site_rounds from anon, authenticated;
grant select (id, season_key, closes_at, closed_at, created_at, spotify_playlist, youtube_playlist, playlists_built_at,
              votes_on_site, voting_closes_at, voting_closed_at, point_budget, max_per_track, nonvoters_keep_points,
              opens_at, songs_per_round, downvotes, max_down_per_track, services, repeat_rule, hide_prompt, hide_prompter)
  on table public.site_rounds to authenticated;

-- The rounds for the pages, newest opening first, the latest 100, with who
-- wrote each and its own roles. For a Spectator in a round that hides
-- them: "Round 3" for the name, no prompt, no prompters, and
-- prompt_hidden / prompter_hidden saying so.
create or replace function public.site_rounds_list()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x.row order by x.opens_at desc), '[]'::jsonb)
    from (
      select r.opens_at, jsonb_build_object(
        'id', r.id, 'season_key', r.season_key,
        'name', case when h.prompt then public.site_round_public_name(r.id) else r.name end,
        'prompt', case when h.prompt then '' else r.prompt end,
        'prompt_hidden', h.prompt, 'prompter_hidden', h.prompter,
        'hide_prompt', r.hide_prompt, 'hide_prompter', r.hide_prompter,
        'opens_at', r.opens_at, 'closes_at', r.closes_at, 'closed_at', r.closed_at, 'created_at', r.created_at,
        'spotify_playlist', r.spotify_playlist, 'youtube_playlist', r.youtube_playlist,
        'votes_on_site', r.votes_on_site, 'voting_closes_at', r.voting_closes_at, 'voting_closed_at', r.voting_closed_at,
        'point_budget', r.point_budget, 'max_per_track', r.max_per_track, 'nonvoters_keep_points', r.nonvoters_keep_points,
        'songs_per_round', r.songs_per_round, 'downvotes', r.downvotes, 'max_down_per_track', r.max_down_per_track,
        'services', r.services, 'repeat_rule', r.repeat_rule,
        'site_round_prompters', case when h.prompter then '[]'::jsonb else coalesce((
          select jsonb_agg(jsonb_build_object('competitor_id', p.competitor_id) order by p.competitor_id)
            from public.site_round_prompters p where p.round_id = r.id), '[]'::jsonb) end,
        'site_round_roles', coalesce((
          select jsonb_agg(jsonb_build_object('competitor_id', o.competitor_id, 'role', o.role) order by o.competitor_id)
            from public.site_round_roles o where o.round_id = r.id), '[]'::jsonb)) as row
        from (select * from public.site_rounds order by opens_at desc limit 100) r
        cross join lateral (select public.site_hides_from(r.id, auth.uid(), 'prompt') as prompt,
                                   public.site_hides_from(r.id, auth.uid(), 'prompter') as prompter) h
       where public.is_member()) x;
$$;

-- Who wrote a round's prompt stays hidden from its Spectators too, when it
-- says so.
drop policy if exists "members read site round prompters" on public.site_round_prompters;
create policy "members read site round prompters" on public.site_round_prompters
  for select to authenticated using (public.is_member() and not public.site_hides_from(round_id, auth.uid(), 'prompter'));

-- A note shown while people vote could give a hidden prompt away, so a
-- Spectator sees notes only once voting has closed in such a round.
drop policy if exists "members read the notes they may see" on public.site_submission_notes;
create policy "members read the notes they may see" on public.site_submission_notes
  for select to authenticated using (
    public.is_member() and (
      public.site_round_phase(round_id) = 'finished'
      or (in_voting and public.site_round_phase(round_id) = 'voting'
          and not public.site_hides_from(round_id, auth.uid(), 'prompt'))));

-- A Spectator's guess at a hidden prompt, and at who wrote it, one per
-- round. score is the prompt guess's 0-5, from Claude when voting closes
-- (the grade-guesses Edge Function) or a commissioner; blank guesses score
-- 0 on their own. Who guessed what shows to members once voting closes.
create table if not exists public.site_prompt_guesses (
  id                 uuid primary key default gen_random_uuid(),
  round_id           uuid not null references public.site_rounds (id) on delete cascade,
  user_id            uuid not null references auth.users (id) on delete cascade,
  guess              text not null default '' check (char_length(guess) <= 280),
  prompter           text references public.players (competitor_id),
  saved_at           timestamptz not null default now(),
  score              smallint check (score between 0 and 5),
  reason             text check (char_length(reason) <= 300),
  graded_by          text check (graded_by in ('claude', 'commissioner', 'blank')),
  grading_started_at timestamptz,
  unique (round_id, user_id)
);
alter table public.site_prompt_guesses enable row level security;
revoke all on table public.site_prompt_guesses from anon, authenticated;

-- Saves the caller's guess while voting is open: a Spectator in a round
-- that hides something, not a commissioner, and only until they first
-- submit their ballot (the voters' lounge, where DJs know the prompt, opens
-- then). An empty guess and no prompter clears it.
create or replace function public.save_prompt_guess(p_round uuid, p_guess text, p_prompter text)
returns void language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  r public.site_rounds%rowtype;
  body text := btrim(coalesce(p_guess, ''));
begin
  if not public.is_member() then
    raise exception 'Only league members can guess.';
  end if;
  select * into r from public.site_rounds where id = p_round;
  if not found then
    raise exception 'That round doesn''t exist.';
  end if;
  if not (r.hide_prompt or r.hide_prompter) then
    raise exception 'This round has nothing hidden to guess.';
  end if;
  if public.site_user_role(p_round, uid) is distinct from 'spectator' then
    raise exception 'Only this round''s Spectators guess.';
  end if;
  if exists (select 1 from public.members m where m.user_id = uid and m.role in ('commissioner', 'admin')) then
    raise exception 'The admin and commissioners can see the prompt, so they don''t guess.';
  end if;
  if public.site_round_phase(p_round) is distinct from 'voting' then
    raise exception 'Guesses go in while voting is open.';
  end if;
  if exists (select 1 from public.site_votes v where v.round_id = p_round and v.user_id = uid) then
    raise exception 'Your guess locked when you submitted your ballot.';
  end if;
  if char_length(body) > 280 then
    raise exception 'A guess can be at most 280 characters.';
  end if;
  if body <> '' and not r.hide_prompt then
    raise exception 'This round shows its prompt.';
  end if;
  if p_prompter is not null then
    if not r.hide_prompter then
      raise exception 'This round shows who wrote its prompt.';
    end if;
    if public.site_round_role(p_round, p_prompter) is distinct from 'dj' then
      raise exception 'Pick one of this round''s DJs.';
    end if;
  end if;
  insert into public.site_prompt_guesses (round_id, user_id, guess, prompter, saved_at)
  values (p_round, uid, body, p_prompter, now())
  on conflict (round_id, user_id) do update set guess = excluded.guess, prompter = excluded.prompter, saved_at = excluded.saved_at;
end;
$$;

-- The caller's own guess, whether it has locked, and its score once
-- voting has closed.
create or replace function public.my_prompt_guess(p_round uuid)
returns table (guess text, prompter text, locked boolean, score smallint, reason text)
language sql stable security definer set search_path = public as $$
  select g.guess, g.prompter,
         exists (select 1 from public.site_votes v where v.round_id = p_round and v.user_id = auth.uid()),
         case when public.site_round_phase(p_round) = 'finished' then g.score end,
         case when public.site_round_phase(p_round) = 'finished' then g.reason end
    from public.site_prompt_guesses g
   where g.round_id = p_round and g.user_id = auth.uid() and public.is_member();
$$;

-- Once voting has closed: every guess, who made it, its score and whether
-- they picked one of the prompt's writers.
create or replace function public.site_round_guesses(p_round uuid)
returns table (guess_id uuid, competitor_id text, guess text, prompter text, score smallint, reason text,
               graded_by text, prompter_correct boolean)
language sql stable security definer set search_path = public as $$
  select g.id, m.competitor_id, g.guess, g.prompter, g.score, g.reason, g.graded_by,
         g.prompter is not null and exists (select 1 from public.site_round_prompters p
                                             where p.round_id = g.round_id and p.competitor_id = g.prompter)
    from public.site_prompt_guesses g
    join public.members m on m.user_id = g.user_id
   where g.round_id = p_round and public.is_member() and public.site_round_phase(p_round) = 'finished'
   order by m.competitor_id;
$$;

-- For the grade-guesses Edge Function only (its secret key): once voting
-- has closed in a round that hid its prompt, the prompt and the guesses
-- still to grade, claimed for 10 minutes so two calls don't grade one
-- twice. A blank guess scores 0 here, without asking anyone.
create or replace function public.prompt_guesses_claim(p_round uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  r public.site_rounds%rowtype;
  out jsonb;
begin
  select * into r from public.site_rounds where id = p_round;
  if not found or not r.hide_prompt or public.site_round_phase(p_round) <> 'finished' then
    return null;
  end if;
  update public.site_prompt_guesses set score = 0, graded_by = 'blank'
   where round_id = p_round and score is null and guess = '';
  with claimed as (
    update public.site_prompt_guesses set grading_started_at = now()
     where round_id = p_round and score is null
       and (grading_started_at is null or grading_started_at < now() - interval '10 minutes')
    returning id, guess)
  select jsonb_build_object('name', r.name, 'prompt', r.prompt,
                            'guesses', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'guess', c.guess)) from claimed c), '[]'::jsonb))
    into out;
  return out;
end;
$$;

-- For the grade-guesses Edge Function only: the scores, [{id, score,
-- reason}]. A guess already scored keeps its score.
create or replace function public.prompt_guesses_grade(p_grades jsonb)
returns int language plpgsql security definer set search_path = public as $$
declare
  n int;
begin
  if jsonb_typeof(p_grades) is distinct from 'array'
     or exists (select 1 from jsonb_array_elements(p_grades) e
                 where jsonb_typeof(e->'score') is distinct from 'number' or (e->>'score')::numeric not in (0, 1, 2, 3, 4, 5)) then
    raise exception 'Scores are whole numbers from 0 to 5.';
  end if;
  update public.site_prompt_guesses g
     set score = (e->>'score')::smallint, reason = left(coalesce(e->>'reason', ''), 300), graded_by = 'claude'
    from jsonb_array_elements(p_grades) e
   where g.id = (e->>'id')::uuid and g.score is null;
  get diagnostics n = row_count;
  return n;
end;
$$;

-- A commissioner sets a guess's score by hand, once voting has closed.
create or replace function public.set_prompt_guess_score(p_guess uuid, p_score int)
returns void language plpgsql security definer set search_path = public as $$
declare
  rid uuid;
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can change a score.';
  end if;
  if p_score is null or p_score not between 0 and 5 then
    raise exception 'A score is from 0 to 5.';
  end if;
  select round_id into rid from public.site_prompt_guesses where id = p_guess;
  if rid is null then
    raise exception 'That guess doesn''t exist.';
  end if;
  if public.site_round_phase(rid) <> 'finished' then
    raise exception 'Scores are set once voting has closed.';
  end if;
  update public.site_prompt_guesses set score = p_score, graded_by = 'commissioner' where id = p_guess;
end;
$$;

-- Sets up a season, as before, and now: each round can hide its prompt
-- and its prompter from Spectators ({hide_prompt, hide_prompter}).
create or replace function public.create_site_season(p jsonb)
returns text language plpgsql security definer set search_path = public as $$
declare
  k text := p->>'key';
  s public.site_seasons%rowtype;
  first_close timestamptz;
  item jsonb;
  opens timestamptz;
  closes timestamptz;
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
    if n = 1 then
      closes := first_close;
      opens := greatest(now(), public.site_add_days(closes, -s.submit_days));
    else
      opens := public.site_add_days(closes, s.vote_days);
      closes := public.site_add_days(opens, s.submit_days);
    end if;
    insert into public.site_rounds (season_key, name, prompt, opens_at, closes_at, votes_on_site, voting_closes_at,
                                    point_budget, max_per_track, nonvoters_keep_points,
                                    songs_per_round, downvotes, max_down_per_track, services, repeat_rule,
                                    hide_prompt, hide_prompter)
    values (k, btrim(coalesce(item->>'name', '')), btrim(coalesce(item->>'prompt', '')), opens, closes, true,
            public.site_add_days(closes, s.vote_days), s.point_budget, s.max_per_track, s.nonvoters_keep_points,
            s.songs_per_round, s.downvotes, s.max_down_per_track, s.services, s.repeat_rule,
            coalesce((item->>'hide_prompt')::boolean, false), coalesce((item->>'hide_prompter')::boolean, false))
    returning id into rid;
    perform public.site_round_people_apply(rid, item->'roles', item->'prompters');
  end loop;
  return k;
end;
$$;

-- The reminder finder, as before, and now: a Spectator in a round that
-- hides its prompt gets "Season 4, Round 3" for its name.
create or replace function public.reminders_claim(p_channels text[])
returns table (round_id uuid, kind text, user_id uuid, channel text, round_name text,
               closes_at timestamptz, email text, subscriptions jsonb)
language sql security definer set search_path = public as $$
  with rounds as (
    select r.*, public.site_round_phase(r.id) as phase,
           coalesce(r.closed_at, r.closes_at) as voting_opened
      from public.site_rounds r),
  targets as (
    select r.id as round_id, 'round_open'::text as kind, m.user_id
      from rounds r cross join public.members m
     where r.phase = 'submitting' and r.opens_at > now() - interval '6 hours'
       and public.site_round_role(r.id, m.competitor_id) = 'dj'
    union all
    select r.id, 'playlist_ready', m.user_id
      from rounds r cross join public.members m
     where r.playlists_built_at is not null and r.playlists_built_at > now() - interval '12 hours'
    union all
    select r.id, k.kind, w.user_id
      from rounds r
      cross join lateral (
        select t.kind from (values
            ('vote_halfway', r.voting_opened + (r.voting_closes_at - r.voting_opened) / 2),
            ('vote_5h', r.voting_closes_at - interval '5 hours'),
            ('vote_2h', r.voting_closes_at - interval '2 hours'),
            ('vote_1h', r.voting_closes_at - interval '1 hour')) as t(kind, due)
         where t.due <= now() and t.due >= r.voting_opened
         order by t.due desc limit 1) k
      join (select o.round_id, o.user_id from public.site_submission_owners o
            union
            select x.id, m.user_id from public.site_rounds x
              join public.site_season_players p on p.season_key = x.season_key
              join public.members m on m.competitor_id = p.competitor_id
             where public.site_round_role(x.id, p.competitor_id) = 'spectator') w on w.round_id = r.id
     where r.phase = 'voting'
       and not exists (select 1 from public.site_votes v where v.round_id = r.id and v.user_id = w.user_id)),
  -- only the kinds the member wants (all, unless they turned one off)
  chosen as (
    select t.* from targets t
     where coalesce((select case when t.kind = 'round_open' then rs.round_open
                                 when t.kind = 'playlist_ready' then rs.playlist_ready
                                 else rs.voting end
                       from public.reminder_settings rs where rs.user_id = t.user_id), true)),
  wanted as (
    select t.round_id, t.kind, t.user_id, 'push'::text as channel from chosen t
     where 'push' = any(p_channels)
       and exists (select 1 from public.push_subscriptions s where s.user_id = t.user_id)
    union all
    select t.round_id, t.kind, t.user_id, 'email' from chosen t
     where 'email' = any(p_channels)
       and coalesce((select rs.email_on from public.reminder_settings rs where rs.user_id = t.user_id), true)
       and exists (select 1 from auth.users u where u.id = t.user_id and u.email is not null)),
  claimed as (
    insert into public.reminders_sent (round_id, kind, user_id, channel)
    select w.round_id, w.kind, w.user_id, w.channel from wanted w
    on conflict do nothing
    returning reminders_sent.round_id, reminders_sent.kind, reminders_sent.user_id, reminders_sent.channel)
  select c.round_id, c.kind, c.user_id, c.channel,
         case when public.site_hides_from(c.round_id, c.user_id, 'prompt')
              then coalesce((select s.name || ', ' from public.site_seasons s where s.key = r.season_key), '')
                   || public.site_round_public_name(r.id)
              else r.name end,
         case when c.kind like 'vote%' then r.voting_closes_at else r.closes_at end,
         case when c.channel = 'email' then (select u.email from auth.users u where u.id = c.user_id) end,
         case when c.channel = 'push' then (
           select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth)), '[]'::jsonb)
             from public.push_subscriptions s where s.user_id = c.user_id) end
    from claimed c join public.site_rounds r on r.id = c.round_id;
$$;

-- Finished rounds voted here, for publish.py, as before, and now: what
-- each hid from its Spectators, and their guesses.
create or replace function public.site_rounds_export()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'rounds', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', r.id, 'season_key', r.season_key, 'name', r.name, 'prompt', r.prompt,
        'created_at', r.opens_at, 'voting_ended_at', coalesce(r.voting_closed_at, r.voting_closes_at),
        'spotify_playlist', r.spotify_playlist, 'point_budget', r.point_budget,
        'nonvoters_keep_points', r.nonvoters_keep_points,
        'hide_prompt', r.hide_prompt, 'hide_prompter', r.hide_prompter,
        -- the Spectators' guesses (README, Hidden prompts and guesses)
        'guesses', coalesce((
          select jsonb_agg(jsonb_build_object(
            'spectator', m.competitor_id, 'guess', g.guess, 'prompter', g.prompter, 'score', g.score,
            'prompter_correct', g.prompter is not null and exists (
              select 1 from public.site_round_prompters p where p.round_id = r.id and p.competitor_id = g.prompter))
            order by m.competitor_id)
            from public.site_prompt_guesses g
            join public.members m on m.user_id = g.user_id
           where g.round_id = r.id), '[]'::jsonb),
        -- who voted without a track (README, Spectators' podium points)
        'spectators', coalesce((
          select jsonb_agg(p.competitor_id order by p.competitor_id)
            from public.site_season_players p
           where p.season_key = r.season_key
             and public.site_round_role(r.id, p.competitor_id) = 'spectator'), '[]'::jsonb),
        'submissions', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', s.id, 'tag', s.tag, 'platform', s.platform, 'track', s.track,
            'title', s.title, 'artist', s.artist, 'spotify_match', s.spotify_match,
            'position', s.position, 'note', coalesce(n.note, ''), 'submitter', m.competitor_id) order by s.tag)
            from public.site_submissions s
            left join public.site_submission_notes n on n.submission_id = s.id
            left join public.site_submission_owners o on o.submission_id = s.id
            left join public.members m on m.user_id = o.user_id
           where s.round_id = r.id), '[]'::jsonb),
        'votes', coalesce((
          select jsonb_agg(jsonb_build_object(
            'submission', v.submission_id, 'voter', m.competitor_id, 'points', v.points,
            'comment', v.comment, 'cast_at', v.cast_at) order by v.submission_id, m.competitor_id)
            from public.site_votes v
            join public.members m on m.user_id = v.user_id
           where v.round_id = r.id), '[]'::jsonb)
      ) order by r.opens_at, r.created_at)
        from public.site_rounds r
       where r.votes_on_site and public.site_round_phase(r.id) = 'finished'), '[]'::jsonb),
    'players', coalesce((select jsonb_object_agg(p.competitor_id, p.name) from public.players p), '{}'::jsonb),
    'seasons', coalesce((select jsonb_object_agg(s.key, s.name) from public.site_seasons s), '{}'::jsonb));
$$;

revoke all on function public.site_rounds_hiding_fixed() from public, anon, authenticated;
-- the policies above call it, and a policy runs with the reader's own
-- rights, so members must be able to run it (found 2026-10-29)
revoke all on function public.site_hides_from(uuid, uuid, text) from public, anon;
grant execute on function public.site_hides_from(uuid, uuid, text) to authenticated;
revoke all on function public.site_round_public_name(uuid) from public, anon, authenticated;
revoke all on function public.site_rounds_list() from public, anon;
grant execute on function public.site_rounds_list() to authenticated;
revoke all on function public.save_prompt_guess(uuid, text, text) from public, anon;
grant execute on function public.save_prompt_guess(uuid, text, text) to authenticated;
revoke all on function public.my_prompt_guess(uuid) from public, anon;
grant execute on function public.my_prompt_guess(uuid) to authenticated;
revoke all on function public.site_round_guesses(uuid) from public, anon;
grant execute on function public.site_round_guesses(uuid) to authenticated;
revoke all on function public.set_prompt_guess_score(uuid, int) from public, anon;
grant execute on function public.set_prompt_guess_score(uuid, int) to authenticated;
revoke all on function public.prompt_guesses_claim(uuid) from public, anon, authenticated;
grant execute on function public.prompt_guesses_claim(uuid) to service_role;
revoke all on function public.prompt_guesses_grade(jsonb) from public, anon, authenticated;
grant execute on function public.prompt_guesses_grade(jsonb) to service_role;

-- Someone new (README, Someone new). The same as
-- supabase/migrations/2026-10-29_add_person.sql.

-- ---------------------------------------------------------------- someone new

create or replace function public.add_player(p_name text)
returns text language plpgsql security definer set search_path = public as $$
declare
  body text := regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g');
  cid text;
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can add someone.';
  end if;
  if char_length(body) not between 1 and 60 then
    raise exception 'A name is 1 to 60 characters.';
  end if;
  -- invites.py finds a player by name, so two can't share one
  if exists (select 1 from public.players p where lower(p.name) = lower(body)) then
    raise exception 'There''s already a player called %.', body;
  end if;
  cid := 'site' || replace(gen_random_uuid()::text, '-', '');
  insert into public.players (competitor_id, name) values (cid, body);
  return cid;
end;
$$;

revoke all on function public.add_player(text) from public, anon;
grant execute on function public.add_player(text) to authenticated;

-- ---------------------------------------------------------------- commissioner tools
-- Pausing a season, the Now panel, nudges, sitting out, the activity log,
-- a round's own days, prompt rotation, scheduled announcements and invite
-- links (README, Commissioner tools). The same as
-- supabase/migrations/2026-11-25_commissioner_tools.sql.

-- ---------------------------------------------------------------- helpers

-- "Tue, Dec 2, 8:00 PM Eastern": the league's own clock, for messages the
-- database writes (it doesn't know the reader's time zone).
create or replace function public.site_when(p_at timestamptz)
returns text language sql stable set search_path = public as $$
  select to_char(p_at at time zone 'America/New_York', 'FMDy, FMMon FMDD, FMHH12:MI AM') || ' Eastern';
$$;

-- A round as members may see it named: "Round 3" while its prompt is
-- hidden from some of them, its name otherwise.
create or replace function public.site_round_label(p_round uuid)
returns text language sql stable security definer set search_path = public as $$
  select case when r.hide_prompt and public.site_round_phase(r.id) <> 'finished'
              then public.site_round_public_name(r.id)
              else public.site_round_public_name(r.id) || ': ' || r.name end
    from public.site_rounds r where r.id = p_round;
$$;

-- Changes made on the database's own account (an early close, a pause
-- moving deadlines, a whole season set up at once) mark the transaction
-- quiet, so the activity log's triggers don't record each row they touch.
create or replace function public.site_quiet()
returns void language sql set search_path = public as $$
  select set_config('pfml.quiet', 'on', true);
$$;

create or replace function public.site_is_quiet()
returns boolean language sql stable set search_path = public as $$
  select coalesce(current_setting('pfml.quiet', true), '') = 'on';
$$;

-- ---------------------------------------------------------------- activity log

-- What the commissioners did, newest first on the Commissioner page. actor
-- null is the site itself (a scheduled pause starting, say). Nobody reads
-- the table directly: site_activity_list() hands it to commissioners.
create table if not exists public.site_activity (
  id         bigint generated always as identity primary key,
  at         timestamptz not null default now(),
  actor      uuid references auth.users (id) on delete set null,
  action     text not null check (char_length(action) between 1 and 300),
  season_key text,
  round_id   uuid
);
create index if not exists site_activity_at on public.site_activity (at desc, id desc);
alter table public.site_activity enable row level security;
revoke all on table public.site_activity from anon, authenticated;

-- One line in the log. The same line twice in one transaction is kept once.
create or replace function public.site_log(p_action text, p_season text, p_round uuid, p_actor uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.site_activity a
              where a.at = now() and a.actor is not distinct from p_actor and a.action = left(p_action, 300)) then
    return;
  end if;
  insert into public.site_activity (actor, action, season_key, round_id)
  values (p_actor, left(p_action, 300), p_season, p_round);
end;
$$;

-- A commissioner's change through a trigger: only when a signed-in
-- commissioner made it, and the transaction isn't quiet.
create or replace function public.site_log_by_commissioner(p_action text, p_season text, p_round uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or public.site_is_quiet() or not public.is_commissioner() then
    return;
  end if;
  perform public.site_log(p_action, p_season, p_round, auth.uid());
end;
$$;

create or replace function public.site_rounds_logged()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  label text;
begin
  if tg_op = 'DELETE' then
    perform public.site_log_by_commissioner('Removed the round "' || old.name || '"', old.season_key, null);
    return null;
  end if;
  label := '"' || new.name || '"';
  if tg_op = 'INSERT' then
    perform public.site_log_by_commissioner('Added the round ' || label, new.season_key, new.id);
    return null;
  end if;
  if new.name is distinct from old.name or new.prompt is distinct from old.prompt then
    perform public.site_log_by_commissioner('Edited the name or prompt of ' || label, new.season_key, new.id);
  end if;
  if new.closed_at is distinct from old.closed_at and new.closed_at is not null then
    perform public.site_log_by_commissioner('Closed submissions early in ' || label, new.season_key, new.id);
  elsif new.closes_at is distinct from old.closes_at then
    perform public.site_log_by_commissioner('Moved ' || label || '''s submission deadline to ' || public.site_when(new.closes_at),
                                            new.season_key, new.id);
  end if;
  if new.voting_closed_at is distinct from old.voting_closed_at and new.voting_closed_at is not null then
    perform public.site_log_by_commissioner('Closed voting early in ' || label, new.season_key, new.id);
  elsif new.voting_closes_at is distinct from old.voting_closes_at and new.voting_closes_at is not null then
    perform public.site_log_by_commissioner('Moved ' || label || '''s voting deadline to ' || public.site_when(new.voting_closes_at),
                                            new.season_key, new.id);
  end if;
  if (new.point_budget, new.max_per_track, new.nonvoters_keep_points, new.songs_per_round, new.downvotes,
      new.max_down_per_track, new.services, new.repeat_rule, new.hide_prompt, new.hide_prompter, new.votes_on_site)
     is distinct from
     (old.point_budget, old.max_per_track, old.nonvoters_keep_points, old.songs_per_round, old.downvotes,
      old.max_down_per_track, old.services, old.repeat_rule, old.hide_prompt, old.hide_prompter, old.votes_on_site) then
    perform public.site_log_by_commissioner('Changed the rules of ' || label, new.season_key, new.id);
  end if;
  return null;
end;
$$;
drop trigger if exists site_rounds_logged on public.site_rounds;
create trigger site_rounds_logged after insert or update or delete on public.site_rounds
  for each row execute function public.site_rounds_logged();

-- A season set up or changed: logged once, and what it does to its rounds
-- after that (laying them out, copying its rules) stays quiet. Only the
-- commissioners' functions write seasons, so this logs even in a quiet
-- transaction.
create or replace function public.site_seasons_logged()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and public.is_commissioner() then
    perform public.site_log(case when tg_op = 'INSERT' then 'Set up the season "' else 'Changed the settings of "' end
                            || new.name || '"', new.key, null, auth.uid());
  end if;
  perform public.site_quiet();
  return null;
end;
$$;
drop trigger if exists site_seasons_logged on public.site_seasons;
create trigger site_seasons_logged after insert or update on public.site_seasons
  for each row execute function public.site_seasons_logged();

create or replace function public.site_season_players_logged()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  k text := coalesce(new.season_key, old.season_key);
begin
  perform public.site_log_by_commissioner('Changed who''s playing in "' || (select s.name from public.site_seasons s where s.key = k) || '"',
                                          k, null);
  return null;
end;
$$;
drop trigger if exists site_season_players_logged on public.site_season_players;
create trigger site_season_players_logged after insert or update or delete on public.site_season_players
  for each row execute function public.site_season_players_logged();

create or replace function public.site_round_people_logged()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  rid uuid := coalesce(new.round_id, old.round_id);
  r public.site_rounds%rowtype;
begin
  select * into r from public.site_rounds where id = rid;
  if found then
    perform public.site_log_by_commissioner(
      case when tg_table_name = 'site_round_prompters' then 'Changed who wrote the prompt of "' else 'Changed the DJs and Spectators of "' end
      || r.name || '"', r.season_key, rid);
  end if;
  return null;
end;
$$;
drop trigger if exists site_round_roles_logged on public.site_round_roles;
create trigger site_round_roles_logged after insert or update or delete on public.site_round_roles
  for each row execute function public.site_round_people_logged();
drop trigger if exists site_round_prompters_logged on public.site_round_prompters;
create trigger site_round_prompters_logged after insert or update or delete on public.site_round_prompters
  for each row execute function public.site_round_people_logged();

create or replace function public.site_members_logged()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.role is distinct from old.role then
    perform public.site_log_by_commissioner(
      'Made ' || (select p.name from public.players p where p.competitor_id = new.competitor_id)
      || case when new.role = 'commissioner' then ' a commissioner' else ' a member again' end, null, null);
  end if;
  return null;
end;
$$;
drop trigger if exists site_members_logged on public.members;
create trigger site_members_logged after update of role on public.members
  for each row execute function public.site_members_logged();

create or replace function public.site_players_logged()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform public.site_log_by_commissioner('Added ' || new.name || ' to the league', null, null);
  return null;
end;
$$;
drop trigger if exists site_players_logged on public.players;
create trigger site_players_logged after insert on public.players
  for each row execute function public.site_players_logged();

-- The log for the Commissioner page, newest first, a page at a time
-- (p_before: the last id of the page before).
create or replace function public.site_activity_list(p_before bigint, p_limit int)
returns table (id bigint, at timestamptz, who text, action text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can read the activity log.';
  end if;
  return query
    select a.id, a.at,
           case when a.actor is null then 'The site'
                else coalesce((select p.name from public.members m join public.players p on p.competitor_id = m.competitor_id
                                where m.user_id = a.actor), 'A former commissioner') end,
           a.action
      from public.site_activity a
     where p_before is null or a.id < p_before
     order by a.id desc
     limit least(greatest(coalesce(p_limit, 50), 1), 200);
end;
$$;

-- ---------------------------------------------------------------- notifications to one member

-- A push to one member, sent by the send-reminders timer through
-- announcements_claim (so the Edge Function needs no change): a nudge, a
-- sit-out answer, a prompt to write. Nobody reads these but the claim.
create table if not exists public.site_push_notices (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references auth.users (id) on delete cascade,
  kind       text not null check (kind in ('nudge_submit', 'nudge_vote', 'sitout', 'rotation')),
  author     text not null check (char_length(author) between 1 and 80),
  body       text not null check (char_length(body) between 1 and 1000),
  created_at timestamptz not null default now(),
  pushed_at  timestamptz
);
create index if not exists site_push_notices_waiting on public.site_push_notices (created_at) where pushed_at is null;
alter table public.site_push_notices enable row level security;
revoke all on table public.site_push_notices from anon, authenticated;

-- The name a notice is from: the member who caused it, or the site.
create or replace function public.site_author(p_user uuid)
returns text language sql stable security definer set search_path = public as $$
  select coalesce((select p.name from public.members m join public.players p on p.competitor_id = m.competitor_id
                    where m.user_id = p_user), 'PFML');
$$;

create or replace function public.site_notify(p_user uuid, p_kind text, p_author text, p_body text)
returns void language sql security definer set search_path = public as $$
  insert into public.site_push_notices (user_id, kind, author, body)
  select p_user, p_kind, left(p_author, 80), left(p_body, 1000) where p_user is not null;
$$;

create or replace function public.site_notify_commissioners(p_kind text, p_author text, p_body text)
returns void language sql security definer set search_path = public as $$
  insert into public.site_push_notices (user_id, kind, author, body)
  select m.user_id, p_kind, left(p_author, 80), left(p_body, 1000)
    from public.members m where m.role in ('commissioner', 'admin');
$$;

-- ---------------------------------------------------------------- a round's own days

-- A round can take more (or fewer) days than its season's to submit and to
-- vote: a holiday round, say. Null is the season's.
alter table public.site_rounds add column if not exists submit_days smallint check (submit_days between 1 and 14);
alter table public.site_rounds add column if not exists vote_days smallint check (vote_days between 1 and 14);
grant select (submit_days, vote_days) on table public.site_rounds to authenticated;

-- ---------------------------------------------------------------- sitting a round out

-- A player who asked to sit a round out, and whether a commissioner said
-- yes. Sitting out: no track expected, Accelerated and Speedy don't wait
-- for them, and no reminders or nudges. Members see who (the roster says
-- so); only the functions below write.
create table if not exists public.site_round_sitouts (
  round_id      uuid not null references public.site_rounds (id) on delete cascade,
  competitor_id text not null references public.players (competitor_id),
  status        text not null default 'asked' check (status in ('asked', 'approved')),
  asked_at      timestamptz not null default now(),
  decided_at    timestamptz,
  decided_by    uuid references auth.users (id) on delete set null,
  primary key (round_id, competitor_id)
);
alter table public.site_round_sitouts enable row level security;
drop policy if exists "members read sit-outs" on public.site_round_sitouts;
create policy "members read sit-outs" on public.site_round_sitouts
  for select to authenticated using (public.is_member());
revoke all on table public.site_round_sitouts from anon, authenticated;
grant select (round_id, competitor_id, status, asked_at) on table public.site_round_sitouts to authenticated;

create or replace function public.site_sitting_out(p_round uuid, p_competitor text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.site_round_sitouts x
                  where x.round_id = p_round and x.competitor_id = p_competitor and x.status = 'approved');
$$;

-- ---------------------------------------------------------------- pausing a season

-- A season's pause: now, at a set time, or once a round's voting closes;
-- until a set time, or until a commissioner resumes it. One open at a time
-- per season. While it's on, time stops: when it starts, every deadline
-- still ahead moves out by the pause (whole days, so each keeps its time of
-- day: hold_days; a year when there's no resume time yet), and when it
-- ends they settle at the length it really took, rounded up to whole days,
-- so the round that was open gets back at least the time it had left.
create table if not exists public.site_season_pauses (
  id          uuid primary key default gen_random_uuid(),
  season_key  text not null references public.site_seasons (key) on delete cascade,
  starts_at   timestamptz,
  after_round uuid references public.site_rounds (id) on delete cascade,
  resume_at   timestamptz,
  note        text not null default '' check (char_length(note) <= 300),
  started_at  timestamptz,
  hold_days   int,
  ended_at    timestamptz,
  created_by  uuid references auth.users (id) on delete set null,
  created_at  timestamptz not null default now(),
  check (starts_at is not null or after_round is not null),
  check (starts_at is null or after_round is null)
);
create unique index if not exists site_season_pauses_one_open on public.site_season_pauses (season_key) where ended_at is null;
alter table public.site_season_pauses enable row level security;
revoke all on table public.site_season_pauses from anon, authenticated;

-- Whole days on the league's clock from p_from to at least p_to.
create or replace function public.site_days_until(p_from timestamptz, p_to timestamptz)
returns int language plpgsql stable set search_path = public as $$
declare
  n int;
begin
  if p_to <= p_from then
    return 0;
  end if;
  n := greatest(floor(extract(epoch from (p_to - p_from)) / 86400)::int - 1, 0);
  while public.site_add_days(p_from, n) < p_to loop
    n := n + 1;
  end loop;
  return n;
end;
$$;

-- Whether a season is paused now: a pause that has started, or one whose
-- time has come that the timer hasn't started yet (it runs every minute).
create or replace function public.site_season_paused(p_season text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.site_season_pauses p
                  where p.season_key = p_season and p.ended_at is null
                    and (p.started_at is not null or p.starts_at <= now()
                         or (p.after_round is not null and public.site_round_phase(p.after_round) = 'finished')));
$$;

create or replace function public.site_round_paused(p_round uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select public.site_season_paused(r.season_key) from public.site_rounds r where r.id = p_round), false);
$$;

-- Moves a season's deadlines after p_from by p_days (earlier when
-- negative): a round not open by then, and every deadline still ahead.
create or replace function public.site_pause_move(p_season text, p_from timestamptz, p_days int)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_days = 0 then
    return;
  end if;
  perform public.site_quiet();
  update public.site_rounds set
    opens_at = case when opens_at >= p_from then public.site_add_days(opens_at, p_days) else opens_at end,
    closes_at = case when closed_at is null and closes_at > p_from then public.site_add_days(closes_at, p_days) else closes_at end,
    voting_closes_at = case when voting_closed_at is null and voting_closes_at > p_from
                            then public.site_add_days(voting_closes_at, p_days) else voting_closes_at end
   where season_key = p_season;
end;
$$;

-- The announcement a pause makes when it starts, changes or ends: from the
-- commissioner who set it, to the season's players.
create or replace function public.site_pause_announce(p_pause uuid, p_what text)
returns void language plpgsql security definer set search_path = public as $$
declare
  p public.site_season_pauses%rowtype;
  s_name text;
  body text;
  r public.site_rounds%rowtype;
  phase text;
begin
  select * into p from public.site_season_pauses where id = p_pause;
  select name into s_name from public.site_seasons where key = p.season_key;
  if p_what = 'ended' then
    body := s_name || ' is back on.';
    select * into r from public.site_rounds x
     where x.season_key = p.season_key and public.site_round_phase(x.id) in ('submitting', 'voting')
     order by x.opens_at limit 1;
    if found then
      phase := public.site_round_phase(r.id);
      body := body || ' ' || public.site_round_label(r.id)
              || case when phase = 'submitting' then ' takes tracks until ' || public.site_when(r.closes_at)
                      else ' takes votes until ' || public.site_when(r.voting_closes_at) end || '.';
    end if;
  else
    body := s_name || ' is paused '
            || case when p.resume_at is null then 'until the commissioners resume it'
                    else 'until ' || public.site_when(p.resume_at) end
            || '. Nothing can be submitted or voted on until then, and every deadline moves later by the pause.'
            || case when p_what = 'changed' then ' (The resume time changed.)' else '' end;
    if p.note <> '' then
      body := body || E'\n\n' || p.note;
    end if;
  end if;
  perform public.site_quiet();
  insert into public.site_announcements (body, created_by, season_key) values (left(body, 1000), p.created_by, p.season_key);
end;
$$;

-- Starts a pause at p_at: time stops there.
create or replace function public.site_pause_begin(p_pause uuid, p_at timestamptz, p_actor uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  p public.site_season_pauses%rowtype;
  h int;
begin
  select * into p from public.site_season_pauses where id = p_pause for update;
  if not found or p.started_at is not null or p.ended_at is not null then
    return;
  end if;
  h := case when p.resume_at is null then 365 else public.site_days_until(p_at, p.resume_at) end;
  update public.site_season_pauses set started_at = p_at, hold_days = h where id = p_pause;
  perform public.site_pause_move(p.season_key, p_at, h);
  perform public.site_pause_announce(p_pause, 'started');
  if p_actor is null then
    perform public.site_log('The scheduled pause of "' || (select name from public.site_seasons where key = p.season_key)
                            || '" started', p.season_key, null, null);
  end if;
end;
$$;

-- Ends a pause at p_at: deadlines settle at the pause's real length.
create or replace function public.site_pause_end(p_pause uuid, p_at timestamptz, p_actor uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  p public.site_season_pauses%rowtype;
  n int;
begin
  select * into p from public.site_season_pauses where id = p_pause for update;
  if not found or p.ended_at is not null or p.started_at is null then
    return;
  end if;
  n := public.site_days_until(p.started_at, greatest(p_at, p.started_at));
  perform public.site_pause_move(p.season_key, p.started_at, n - p.hold_days);
  update public.site_season_pauses set ended_at = greatest(p_at, p.started_at), hold_days = n where id = p_pause;
  perform public.site_pause_announce(p_pause, 'ended');
  if p_actor is null then
    perform public.site_log('"' || (select name from public.site_seasons where key = p.season_key)
                            || '" resumed at its set time', p.season_key, null, null);
  end if;
end;
$$;

-- ---------------------------------------------------------------- prompt rotation

-- Round N's winner writes Round N+2's prompt (Season 3's rule), in a
-- season that turns it on. A commissioner approves it before it shows.
alter table public.site_seasons add column if not exists prompt_rotation boolean not null default false;

-- One row per finished round in such a season: whose turn it gave and for
-- which round (status 'none' when there was nothing to give).
create table if not exists public.site_prompt_turns (
  id          uuid primary key default gen_random_uuid(),
  from_round  uuid not null unique references public.site_rounds (id) on delete cascade,
  round_id    uuid unique references public.site_rounds (id) on delete cascade,
  writers     text[] not null default '{}',
  status      text not null default 'waiting' check (status in ('waiting', 'sent', 'approved', 'none')),
  name        text not null default '' check (char_length(name) <= 120),
  prompt      text not null default '' check (char_length(prompt) <= 2000),
  sent_at     timestamptz,
  decided_at  timestamptz,
  decided_by  uuid references auth.users (id) on delete set null,
  created_at  timestamptz not null default now()
);
alter table public.site_prompt_turns enable row level security;
revoke all on table public.site_prompt_turns from anon, authenticated;

-- A finished round's winners: the owners of its top-scoring track (more
-- than one on a tie), by the points that count. None when nothing scored.
create or replace function public.site_round_winners(p_round uuid)
returns text[] language sql stable security definer set search_path = public as $$
  with t as (
    select m.competitor_id,
           case when r.nonvoters_keep_points
                     or exists (select 1 from public.site_votes v where v.round_id = p_round and v.user_id = o.user_id)
                then coalesce((select sum(v.points) from public.site_votes v where v.submission_id = s.id), 0)
                else coalesce((select sum(least(v.points, 0)) from public.site_votes v where v.submission_id = s.id), 0) end as pts
      from public.site_submissions s
      join public.site_rounds r on r.id = s.round_id
      join public.site_submission_owners o on o.submission_id = s.id
      join public.members m on m.user_id = o.user_id
     where s.round_id = p_round)
  select coalesce(array_agg(distinct t.competitor_id order by t.competitor_id), '{}')
    from t where t.pts > 0 and t.pts = (select max(pts) from t);
$$;

-- Gives out the turns for rounds that have finished since the last run.
create or replace function public.site_rotation_tick()
returns void language plpgsql security definer set search_path = public as $$
declare
  x record;
  target uuid;
  who text[];
  label text;
begin
  for x in select r.id, r.season_key, r.opens_at, r.name
             from public.site_rounds r join public.site_seasons s on s.key = r.season_key
            where s.prompt_rotation and public.site_round_phase(r.id) = 'finished'
              and not exists (select 1 from public.site_prompt_turns t where t.from_round = r.id) loop
    select y.id into target from public.site_rounds y
     where y.season_key = x.season_key and (y.opens_at, y.id) > (x.opens_at, x.id)
     order by y.opens_at, y.id offset 1 limit 1;
    who := public.site_round_winners(x.id);
    if target is null or cardinality(who) = 0 or public.site_round_phase(target) <> 'upcoming'
       or exists (select 1 from public.site_prompt_turns t where t.round_id = target) then
      insert into public.site_prompt_turns (from_round, round_id, writers, status) values (x.id, null, '{}', 'none');
      continue;
    end if;
    insert into public.site_prompt_turns (from_round, round_id, writers) values (x.id, target, who);
    label := public.site_round_public_name(target);
    insert into public.site_push_notices (user_id, kind, author, body)
    select m.user_id, 'rotation', 'PFML',
           'You won "' || x.name || '", so you write the prompt for ' || label
           || '. It opens ' || public.site_when((select opens_at from public.site_rounds where id = target))
           || '. Write it on Home.'
      from public.members m where m.competitor_id = any(who);
  end loop;
end;
$$;

-- The caller's turns to write a prompt, while the round hasn't opened.
create or replace function public.my_prompt_turns()
returns table (round_id uuid, round_label text, opens_at timestamptz, from_round_name text, status text,
               name text, prompt text, writers text[])
language sql stable security definer set search_path = public as $$
  select t.round_id, public.site_round_public_name(t.round_id), r.opens_at, f.name, t.status, t.name, t.prompt,
         array(select p.name from public.players p where p.competitor_id = any(t.writers) order by p.name)
    from public.site_prompt_turns t
    join public.site_rounds r on r.id = t.round_id
    join public.site_rounds f on f.id = t.from_round
    join public.members m on m.user_id = auth.uid()
   where m.competitor_id = any(t.writers) and t.status in ('waiting', 'sent')
     and public.site_round_phase(t.round_id) = 'upcoming'
   order by r.opens_at;
$$;

-- A writer sends their prompt for a commissioner to approve. Any writer of
-- a tied turn can, and send again to change it until it's approved.
create or replace function public.send_prompt_turn(p_round uuid, p_name text, p_prompt text)
returns void language plpgsql security definer set search_path = public as $$
declare
  t public.site_prompt_turns%rowtype;
  me text;
begin
  select competitor_id into me from public.members where user_id = auth.uid();
  select * into t from public.site_prompt_turns where round_id = p_round for update;
  if me is null or not found or not (me = any(t.writers)) then
    raise exception 'It isn''t your turn to write this round''s prompt.';
  end if;
  if t.status not in ('waiting', 'sent') or public.site_round_phase(p_round) <> 'upcoming' then
    raise exception 'This prompt can''t change any more.';
  end if;
  if char_length(btrim(coalesce(p_name, ''))) not between 1 and 120 then
    raise exception 'Give the round a name, up to 120 characters.';
  end if;
  if char_length(btrim(coalesce(p_prompt, ''))) not between 1 and 2000 then
    raise exception 'Write the prompt, up to 2000 characters.';
  end if;
  update public.site_prompt_turns set status = 'sent', name = btrim(p_name), prompt = btrim(p_prompt), sent_at = now()
   where id = t.id;
  perform public.site_notify_commissioners('rotation', public.site_author(auth.uid()),
    'Sent the prompt for ' || public.site_round_public_name(p_round) || ': "' || btrim(p_name)
    || '". Approve it on the Commissioner page.');
end;
$$;

-- The commissioners' list of turns not settled yet.
create or replace function public.site_prompt_turns_list()
returns table (round_id uuid, round_label text, opens_at timestamptz, from_round_name text, status text,
               name text, prompt text, writers text[], sent_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can see prompt turns.';
  end if;
  return query
    select t.round_id, public.site_round_public_name(t.round_id), r.opens_at, f.name, t.status, t.name, t.prompt,
           array(select p.name from public.players p where p.competitor_id = any(t.writers) order by p.name), t.sent_at
      from public.site_prompt_turns t
      join public.site_rounds r on r.id = t.round_id
      join public.site_rounds f on f.id = t.from_round
     where t.status in ('waiting', 'sent') and public.site_round_phase(t.round_id) = 'upcoming'
     order by r.opens_at;
end;
$$;

-- A commissioner approves a sent prompt (edited if they like): it becomes
-- the round's name and prompt, and its writers the round's prompters. Or
-- drops the turn (p_name null), to write the prompt some other way.
create or replace function public.decide_prompt_turn(p_round uuid, p_name text, p_prompt text)
returns void language plpgsql security definer set search_path = public as $$
declare
  t public.site_prompt_turns%rowtype;
  label text;
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can approve a prompt.';
  end if;
  select * into t from public.site_prompt_turns where round_id = p_round for update;
  if not found or t.status not in ('waiting', 'sent') then
    raise exception 'There''s no prompt waiting for this round.';
  end if;
  label := public.site_round_public_name(p_round);
  if p_name is null then
    update public.site_prompt_turns set status = 'none', decided_at = now(), decided_by = auth.uid() where id = t.id;
    perform public.site_log('Dropped the prompt turn for ' || label, null, p_round, auth.uid());
    return;
  end if;
  if public.site_round_phase(p_round) <> 'upcoming' then
    raise exception 'This round has opened, so its prompt is set.';
  end if;
  if char_length(btrim(p_name)) not between 1 and 120 or char_length(btrim(coalesce(p_prompt, ''))) not between 1 and 2000 then
    raise exception 'A round needs a name (up to 120 characters) and a prompt (up to 2000).';
  end if;
  perform public.site_quiet();
  update public.site_rounds set name = btrim(p_name), prompt = btrim(p_prompt) where id = p_round;
  perform public.site_round_people_apply(p_round, null, to_jsonb(t.writers));
  update public.site_prompt_turns set status = 'approved', name = btrim(p_name), prompt = btrim(p_prompt),
         decided_at = now(), decided_by = auth.uid() where id = t.id;
  perform public.site_log('Approved the prompt for ' || label || ': "' || btrim(p_name) || '"', null, p_round, auth.uid());
  insert into public.site_push_notices (user_id, kind, author, body)
  select m.user_id, 'rotation', public.site_author(auth.uid()),
         'Your prompt for ' || label || ' is in: "' || btrim(p_name) || '".'
    from public.members m where m.competitor_id = any(t.writers);
end;
$$;

-- Turns rotation on or off for a season.
create or replace function public.set_site_season_rotation(p_key text, p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can change a season.';
  end if;
  if p_on is null or not exists (select 1 from public.site_seasons where key = p_key) then
    raise exception 'That season doesn''t exist.';
  end if;
  -- rounds that finished before it was on don't hand out turns
  if p_on then
    insert into public.site_prompt_turns (from_round, round_id, writers, status)
    select r.id, null, '{}', 'none' from public.site_rounds r
     where r.season_key = p_key and public.site_round_phase(r.id) = 'finished'
    on conflict (from_round) do nothing;
  end if;
  update public.site_seasons set prompt_rotation = p_on where key = p_key;
end;
$$;

-- ---------------------------------------------------------------- the timer

-- Run every minute (pg_cron, below) and by the pause functions: starts
-- pauses whose time has come, ends those due to end, and hands out prompt
-- turns. Safe to run twice at once.
create or replace function public.site_pause_tick()
returns void language plpgsql security definer set search_path = public as $$
declare
  p record;
  at timestamptz;
begin
  perform pg_advisory_xact_lock(hashtext('pfml.site_pause_tick'));
  for p in select x.id, x.starts_at, x.after_round from public.site_season_pauses x
            where x.ended_at is null and x.started_at is null
              and (x.starts_at <= now()
                   or (x.after_round is not null and public.site_round_phase(x.after_round) = 'finished')) loop
    if p.starts_at is not null then
      at := p.starts_at;
    else
      select coalesce(r.voting_closed_at, r.voting_closes_at) into at from public.site_rounds r where r.id = p.after_round;
    end if;
    perform public.site_pause_begin(p.id, least(coalesce(at, now()), now()), null);
  end loop;
  for p in select x.id, x.resume_at from public.site_season_pauses x
            where x.ended_at is null and x.started_at is not null and x.resume_at <= now() loop
    perform public.site_pause_end(p.id, p.resume_at, null);
  end loop;
  perform public.site_rotation_tick();
end;
$$;

-- ---------------------------------------------------------------- what commissioners call

-- Pauses a season: now (both null), at p_starts_at, or once p_after_round's
-- voting closes; until p_resume_at, or (null) until resumed.
create or replace function public.pause_season(p_key text, p_starts_at timestamptz, p_after_round uuid,
                                               p_resume_at timestamptz, p_note text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  s public.site_seasons%rowtype;
  ar public.site_rounds%rowtype;
  begins timestamptz;
  pid uuid;
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can pause a season.';
  end if;
  select * into s from public.site_seasons where key = p_key;
  if not found then
    raise exception 'That season doesn''t exist.';
  end if;
  perform public.site_pause_tick();
  if exists (select 1 from public.site_season_pauses where season_key = p_key and ended_at is null) then
    raise exception 'This season already has a pause. Change or end that one first.';
  end if;
  if p_starts_at is not null and p_after_round is not null then
    raise exception 'Pick one: a time, or after a round''s voting.';
  end if;
  if char_length(coalesce(p_note, '')) > 300 then
    raise exception 'The note can be at most 300 characters.';
  end if;
  if p_after_round is not null then
    select * into ar from public.site_rounds where id = p_after_round;
    if not found or ar.season_key <> p_key then
      raise exception 'That round isn''t in this season.';
    end if;
    if public.site_round_phase(ar.id) = 'finished' then
      raise exception 'That round''s voting has already closed.';
    end if;
    begins := ar.voting_closes_at;
  else
    begins := greatest(coalesce(p_starts_at, now()), now());
    if begins > now() + interval '365 days' then
      raise exception 'A pause can be scheduled up to a year ahead.';
    end if;
  end if;
  if p_resume_at is not null and (p_resume_at <= begins or p_resume_at <= now() + interval '1 minute') then
    raise exception 'The league has to resume after the pause starts.';
  end if;
  if p_resume_at is not null and p_resume_at > begins + interval '365 days' then
    raise exception 'A pause can last up to a year.';
  end if;
  insert into public.site_season_pauses (season_key, starts_at, after_round, resume_at, note, created_by)
  values (p_key, case when p_after_round is null then begins end, p_after_round, p_resume_at, btrim(coalesce(p_note, '')), auth.uid())
  returning id into pid;
  if p_after_round is null and begins <= now() then
    perform public.site_log('Paused "' || s.name || '" '
                            || case when p_resume_at is null then 'until resumed' else 'until ' || public.site_when(p_resume_at) end,
                            p_key, null, auth.uid());
    perform public.site_pause_begin(pid, now(), auth.uid());
  else
    perform public.site_log('Scheduled a pause of "' || s.name || '" '
                            || case when p_after_round is null then 'from ' || public.site_when(begins)
                                    else 'after "' || ar.name || '" finishes voting' end
                            || case when p_resume_at is null then ', until resumed' else ', until ' || public.site_when(p_resume_at) end,
                            p_key, null, auth.uid());
  end if;
  return pid;
end;
$$;

-- Changes when a season's pause ends (null: until resumed by hand).
create or replace function public.set_pause_resume(p_key text, p_resume_at timestamptz)
returns void language plpgsql security definer set search_path = public as $$
declare
  p public.site_season_pauses%rowtype;
  h int;
  begins timestamptz;
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can change a pause.';
  end if;
  perform public.site_pause_tick();
  select * into p from public.site_season_pauses where season_key = p_key and ended_at is null for update;
  if not found then
    raise exception 'This season isn''t paused.';
  end if;
  begins := coalesce(p.started_at, p.starts_at,
                     (select voting_closes_at from public.site_rounds where id = p.after_round), now());
  if p_resume_at is not null and (p_resume_at <= greatest(begins, now() + interval '1 minute')) then
    raise exception 'The league has to resume after the pause starts, and in the future.';
  end if;
  if p_resume_at is not null and p_resume_at > begins + interval '365 days' then
    raise exception 'A pause can last up to a year.';
  end if;
  update public.site_season_pauses set resume_at = p_resume_at where id = p.id;
  if p.started_at is not null then
    h := case when p_resume_at is null then 365 else public.site_days_until(p.started_at, p_resume_at) end;
    perform public.site_pause_move(p.season_key, p.started_at, h - p.hold_days);
    update public.site_season_pauses set hold_days = h where id = p.id;
    perform public.site_pause_announce(p.id, 'changed');
  end if;
  perform public.site_log('Set "' || (select name from public.site_seasons where key = p_key) || '" to resume '
                          || case when p_resume_at is null then 'when resumed by hand' else public.site_when(p_resume_at) end,
                          p_key, null, auth.uid());
end;
$$;

-- Resumes a paused season now, or cancels a pause that hasn't started.
create or replace function public.resume_season(p_key text)
returns void language plpgsql security definer set search_path = public as $$
declare
  p public.site_season_pauses%rowtype;
  s_name text;
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can resume a season.';
  end if;
  perform public.site_pause_tick();
  select * into p from public.site_season_pauses where season_key = p_key and ended_at is null for update;
  if not found then
    raise exception 'This season isn''t paused.';
  end if;
  select name into s_name from public.site_seasons where key = p_key;
  if p.started_at is null then
    delete from public.site_season_pauses where id = p.id;
    perform public.site_log('Cancelled the scheduled pause of "' || s_name || '"', p_key, null, auth.uid());
    return;
  end if;
  perform public.site_log('Resumed "' || s_name || '"', p_key, null, auth.uid());
  perform public.site_pause_end(p.id, now(), auth.uid());
end;
$$;

-- The pauses members see (Home's strip): each season's open pause, started
-- or not.
create or replace function public.site_pauses()
returns table (season_key text, season_name text, state text, starts_at timestamptz, after_round_label text,
               resume_at timestamptz, started_at timestamptz, note text)
language sql stable security definer set search_path = public as $$
  select p.season_key, s.name,
         case when public.site_season_paused(p.season_key) then 'paused' else 'scheduled' end,
         coalesce(p.starts_at, (select r.voting_closes_at from public.site_rounds r where r.id = p.after_round)),
         case when p.after_round is not null then public.site_round_label(p.after_round) end,
         p.resume_at, p.started_at, p.note
    from public.site_season_pauses p
    join public.site_seasons s on s.key = p.season_key
   where p.ended_at is null and public.is_member()
   order by s.key;
$$;

-- More time for the round that's open: the deadline it's working to
-- moves out by p_hours, or p_days on the league's clock, and so does
-- everything after it in the season.
create or replace function public.extend_site_round(p_round uuid, p_hours int, p_days int)
returns timestamptz language plpgsql security definer set search_path = public as $$
declare
  r public.site_rounds%rowtype;
  phase text;
  later timestamptz;
  moved timestamptz;
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can move a deadline.';
  end if;
  if coalesce(p_hours, 0) < 0 or coalesce(p_days, 0) < 0 or (coalesce(p_hours, 0) = 0) = (coalesce(p_days, 0) = 0)
     or p_hours > 72 or p_days > 14 then
    raise exception 'Add 1 to 72 hours, or 1 to 14 days.';
  end if;
  select * into r from public.site_rounds where id = p_round for update;
  if not found then
    raise exception 'That round doesn''t exist.';
  end if;
  if public.site_round_paused(p_round) then
    raise exception 'The league is paused. Resume it before changing a deadline.';
  end if;
  phase := public.site_round_phase(p_round);
  if phase not in ('submitting', 'voting') then
    raise exception 'Only a round taking tracks or votes has a deadline to move.';
  end if;
  later := case when phase = 'submitting' then r.closes_at else r.voting_closes_at end;
  perform public.site_quiet();
  update public.site_rounds x set
    opens_at = case when x.id <> p_round and x.opens_at >= later
                    then case when p_days > 0 then public.site_add_days(x.opens_at, p_days) else x.opens_at + make_interval(hours => p_hours) end
                    else x.opens_at end,
    closes_at = case when x.closed_at is null and x.closes_at >= later
                     then case when p_days > 0 then public.site_add_days(x.closes_at, p_days) else x.closes_at + make_interval(hours => p_hours) end
                     else x.closes_at end,
    voting_closes_at = case when x.voting_closed_at is null and x.voting_closes_at >= later
                            then case when p_days > 0 then public.site_add_days(x.voting_closes_at, p_days)
                                      else x.voting_closes_at + make_interval(hours => p_hours) end
                            else x.voting_closes_at end
   where x.id = p_round or (r.season_key is not null and x.season_key = r.season_key
                            and exists (select 1 from public.site_seasons s where s.key = r.season_key));
  select case when phase = 'submitting' then closes_at else voting_closes_at end into moved from public.site_rounds where id = p_round;
  perform public.site_log('Gave "' || r.name || '" '
                          || case when p_days > 0 then p_days || case when p_days = 1 then ' more day' else ' more days' end
                                  else p_hours || case when p_hours = 1 then ' more hour' else ' more hours' end end
                          || ' to ' || case when phase = 'submitting' then 'submit' else 'vote' end
                          || ', until ' || public.site_when(moved), r.season_key, p_round, auth.uid());
  return moved;
end;
$$;

-- Everyone playing a round and where they stand, for the Now panel: their
-- role, whether they've joined the site, how many tracks they've sent (never
-- which), whether they've voted, and whether they're sitting it out.
create or replace function public.site_round_status(p_round uuid)
returns table (competitor_id text, name text, role text, joined boolean, tracks int, voted boolean, sitting text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can see who''s in.';
  end if;
  return query
    select p.competitor_id, pl.name, public.site_round_role(p_round, p.competitor_id), m.user_id is not null,
           (select count(*)::int from public.site_submission_owners o where o.round_id = p_round and o.user_id = m.user_id),
           exists (select 1 from public.site_votes v where v.round_id = p_round and v.user_id = m.user_id),
           (select x.status from public.site_round_sitouts x where x.round_id = p_round and x.competitor_id = p.competitor_id)
      from public.site_rounds r
      join public.site_season_players p on p.season_key = r.season_key
      join public.players pl on pl.competitor_id = p.competitor_id
      left join public.members m on m.competitor_id = p.competitor_id
     where r.id = p_round
     order by pl.name;
end;
$$;

-- Who a round is still waiting on, by member: DJs short of tracks while it
-- takes them, and while it takes votes, everyone with a track and every
-- Spectator who hasn't voted. Never anyone sitting it out.
create or replace function public.site_round_waiting(p_round uuid)
returns table (competitor_id text, user_id uuid)
language sql stable security definer set search_path = public as $$
  select p.competitor_id, m.user_id
    from public.site_rounds r
    join public.site_season_players p on p.season_key = r.season_key
    join public.members m on m.competitor_id = p.competitor_id
   where r.id = p_round and not public.site_sitting_out(p_round, p.competitor_id)
     and case public.site_round_phase(p_round)
           when 'submitting' then public.site_round_role(p_round, p.competitor_id) = 'dj'
             and (select count(*) from public.site_submission_owners o where o.round_id = p_round and o.user_id = m.user_id)
                 < r.songs_per_round
           when 'voting' then (public.site_round_role(p_round, p.competitor_id) = 'spectator'
                               or exists (select 1 from public.site_submission_owners o where o.round_id = p_round and o.user_id = m.user_id))
             and not exists (select 1 from public.site_votes v where v.round_id = p_round and v.user_id = m.user_id)
           else false end;
$$;

-- Records when a round was nudged, for the wait between nudges.
create table if not exists public.site_nudges (
  id       bigint generated always as identity primary key,
  round_id uuid not null references public.site_rounds (id) on delete cascade,
  phase    text not null check (phase in ('submitting', 'voting')),
  at       timestamptz not null default now(),
  by_user  uuid references auth.users (id) on delete set null,
  sent     int not null default 0
);
create index if not exists site_nudges_round on public.site_nudges (round_id, at desc);
alter table public.site_nudges enable row level security;
revoke all on table public.site_nudges from anon, authenticated;

-- Pushes "still waiting on you" to everyone the round is waiting on, at
-- most once every 6 hours a round. Returns how many it went to.
create or replace function public.nudge_round(p_round uuid)
returns int language plpgsql security definer set search_path = public as $$
declare
  r public.site_rounds%rowtype;
  phase text;
  last timestamptz;
  n int;
  label text;
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can nudge.';
  end if;
  select * into r from public.site_rounds where id = p_round;
  if not found or not exists (select 1 from public.site_seasons s where s.key = r.season_key) then
    raise exception 'Only a round in a season set up on the site can be nudged.';
  end if;
  if public.site_round_paused(p_round) then
    raise exception 'The league is paused, so there''s nothing to nudge about.';
  end if;
  phase := public.site_round_phase(p_round);
  if phase not in ('submitting', 'voting') then
    raise exception 'This round isn''t taking tracks or votes.';
  end if;
  select max(x.at) into last from public.site_nudges x where x.round_id = p_round;
  if last > now() - interval '6 hours' then
    raise exception 'This round was nudged less than 6 hours ago. You can nudge again from %.', public.site_when(last + interval '6 hours');
  end if;
  label := public.site_round_label(p_round);
  insert into public.site_push_notices (user_id, kind, author, body)
  select w.user_id, case when phase = 'submitting' then 'nudge_submit' else 'nudge_vote' end, public.site_author(auth.uid()),
         case when phase = 'submitting'
              then 'Still waiting on your track for ' || label || '. Submissions close ' || public.site_when(r.closes_at) || '.'
              else 'Still waiting on your vote in ' || label || '. Voting closes ' || public.site_when(r.voting_closes_at) || '.' end
    from public.site_round_waiting(p_round) w;
  get diagnostics n = row_count;
  if n = 0 then
    raise exception 'Nobody to nudge: everyone''s in.';
  end if;
  insert into public.site_nudges (round_id, phase, by_user, sent) values (p_round, phase, auth.uid(), n);
  perform public.site_log('Nudged ' || n || case when n = 1 then ' player' else ' players' end
                          || case when phase = 'submitting' then ' to send tracks to "' else ' to vote in "' end || r.name || '"',
                          r.season_key, p_round, auth.uid());
  return n;
end;
$$;

-- When a round was last nudged (for the Now panel's button).
create or replace function public.site_round_last_nudge(p_round uuid)
returns timestamptz language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can see nudges.';
  end if;
  return (select max(x.at) from public.site_nudges x where x.round_id = p_round);
end;
$$;

-- A player asks to sit a round out (p_on), or takes the ask back (or the
-- yes, while it still matters). A DJ can until submissions close, with no
-- track in; a Spectator until voting does.
create or replace function public.ask_sit_out(p_round uuid, p_on boolean)
returns text language plpgsql security definer set search_path = public as $$
declare
  me text;
  r public.site_rounds%rowtype;
  phase text;
  role text;
begin
  select competitor_id into me from public.members where user_id = auth.uid();
  if me is null then
    raise exception 'Only league members can sit a round out.';
  end if;
  select * into r from public.site_rounds where id = p_round;
  if not found or not exists (select 1 from public.site_season_players p where p.season_key = r.season_key and p.competitor_id = me) then
    raise exception 'You''re not playing in this round''s season.';
  end if;
  phase := public.site_round_phase(p_round);
  role := public.site_round_role(p_round, me);
  if phase not in ('upcoming', 'submitting') and not (role = 'spectator' and phase = 'voting') then
    raise exception 'It''s too late to change that for this round.';
  end if;
  if not p_on then
    delete from public.site_round_sitouts where round_id = p_round and competitor_id = me;
    return null;
  end if;
  if exists (select 1 from public.site_submission_owners o where o.round_id = p_round and o.user_id = auth.uid()) then
    raise exception 'Take your track out first, then ask to sit the round out.';
  end if;
  if exists (select 1 from public.site_round_sitouts where round_id = p_round and competitor_id = me) then
    return (select status from public.site_round_sitouts where round_id = p_round and competitor_id = me);
  end if;
  insert into public.site_round_sitouts (round_id, competitor_id) values (p_round, me);
  perform public.site_notify_commissioners('sitout', public.site_author(auth.uid()),
    'Asked to sit out ' || public.site_round_label(p_round) || '. Say yes or no on the Commissioner page.');
  return 'asked';
end;
$$;

-- A commissioner says yes (or sets it without an ask) or no.
create or replace function public.decide_sit_out(p_round uuid, p_competitor text, p_approve boolean)
returns void language plpgsql security definer set search_path = public as $$
declare
  r public.site_rounds%rowtype;
  who uuid;
  had text;
  pname text;
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can answer that.';
  end if;
  select * into r from public.site_rounds where id = p_round;
  if not found or not exists (select 1 from public.site_season_players p where p.season_key = r.season_key and p.competitor_id = p_competitor) then
    raise exception 'That player isn''t in this round''s season.';
  end if;
  select user_id into who from public.members where competitor_id = p_competitor;
  select name into pname from public.players where competitor_id = p_competitor;
  select status into had from public.site_round_sitouts where round_id = p_round and competitor_id = p_competitor;
  if p_approve then
    if public.site_round_phase(p_round) not in ('upcoming', 'submitting', 'voting') then
      raise exception 'This round has finished.';
    end if;
    if exists (select 1 from public.site_submission_owners o where o.round_id = p_round and o.user_id = who) then
      raise exception '% has a track in this round, so can''t sit it out.', pname;
    end if;
    insert into public.site_round_sitouts (round_id, competitor_id, status, decided_at, decided_by)
    values (p_round, p_competitor, 'approved', now(), auth.uid())
    on conflict (round_id, competitor_id) do update set status = 'approved', decided_at = now(), decided_by = auth.uid();
    perform public.site_log(pname || ' sits out "' || r.name || '"', r.season_key, p_round, auth.uid());
    perform public.site_notify(who, 'sitout', public.site_author(auth.uid()),
      'You''re sitting out ' || public.site_round_label(p_round) || '. No track needed, and no reminders for it.');
    perform public.site_round_finish_early(p_round);
  else
    delete from public.site_round_sitouts where round_id = p_round and competitor_id = p_competitor;
    if had is not null then
      perform public.site_log(case when had = 'asked' then 'Said no to ' || pname || ' sitting out "' else 'Put ' || pname || ' back in "' end
                              || r.name || '"', r.season_key, p_round, auth.uid());
      perform public.site_notify(who, 'sitout', public.site_author(auth.uid()),
        case when had = 'asked' then 'You''re playing ' || public.site_round_label(p_round) || ' after all: a commissioner said no to sitting it out.'
             else 'You''re back in ' || public.site_round_label(p_round) || '.' end);
    end if;
  end if;
end;
$$;

-- A round's own days, while it hasn't opened (null: the season's).
create or replace function public.set_site_round_days(p_round uuid, p_submit int, p_vote int)
returns void language plpgsql security definer set search_path = public as $$
declare
  r public.site_rounds%rowtype;
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can change a round.';
  end if;
  select * into r from public.site_rounds where id = p_round;
  if not found or not exists (select 1 from public.site_seasons s where s.key = r.season_key) then
    raise exception 'That round isn''t in a season set up on the site.';
  end if;
  if public.site_round_phase(p_round) <> 'upcoming' then
    raise exception 'Only a round that hasn''t opened can change its days. Use the Now panel for the open round.';
  end if;
  if (p_submit is not null and p_submit not between 1 and 14) or (p_vote is not null and p_vote not between 1 and 14) then
    raise exception 'A round takes 1 to 14 days to submit and 1 to 14 to vote.';
  end if;
  update public.site_rounds set submit_days = p_submit, vote_days = p_vote where id = p_round;
  perform public.site_season_reschedule(r.season_key);
  perform public.site_log('Set "' || r.name || '" to '
                          || coalesce(p_submit::text, 'the season''s') || ' days to submit and '
                          || coalesce(p_vote::text, 'the season''s') || ' to vote', r.season_key, p_round, auth.uid());
end;
$$;

-- An invite link for a player who hasn't joined (the admin only): the
-- unused one they already have, or a new one. The page builds
-- https://pfml.fun/?invite=<code> from it.
create or replace function public.create_invite(p_competitor text)
returns text language plpgsql security definer set search_path = public as $$
declare
  code_ text;
  pname text;
begin
  if not public.is_admin() then
    raise exception 'Only the admin can make invite links.';
  end if;
  select name into pname from public.players where competitor_id = p_competitor;
  if pname is null then
    raise exception 'That player doesn''t exist.';
  end if;
  if exists (select 1 from public.members where competitor_id = p_competitor) then
    raise exception '% has already joined.', pname;
  end if;
  select i.code into code_ from public.invites i
   where i.competitor_id = p_competitor and i.claimed_by is null order by i.created_at desc limit 1;
  if code_ is null then
    code_ := replace(gen_random_uuid()::text, '-', '');
    insert into public.invites (code, competitor_id) values (code_, p_competitor);
    perform public.site_log('Made an invite link for ' || pname, null, null, auth.uid());
  end if;
  return code_;
end;
$$;

-- ---------------------------------------------------------------- announcements, scheduled and to one season

alter table public.site_announcements add column if not exists send_at timestamptz;
alter table public.site_announcements add column if not exists season_key text references public.site_seasons (key) on delete cascade;
alter table public.site_announcements add column if not exists edited_at timestamptz;

-- Members see an announcement once its time has come, and one meant for a
-- season only if they play in it. Commissioners see them all.
drop policy if exists "members read announcements" on public.site_announcements;
create policy "members read announcements" on public.site_announcements
  for select to authenticated using (
    public.is_member() and (
      public.is_commissioner()
      or ((send_at is null or send_at <= now())
          and (season_key is null
               or exists (select 1 from public.site_season_players p join public.members m on m.competitor_id = p.competitor_id
                           where p.season_key = site_announcements.season_key and m.user_id = auth.uid())))));

create or replace function public.site_announcements_logged()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform public.site_log_by_commissioner(
    case tg_op when 'INSERT' then case when new.send_at is not null then 'Scheduled an announcement for ' || public.site_when(new.send_at)
                                       else 'Posted an announcement' end
               when 'UPDATE' then 'Edited an announcement'
               else 'Took down an announcement' end, coalesce(new.season_key, old.season_key), null);
  return null;
end;
$$;
drop trigger if exists site_announcements_logged on public.site_announcements;
create trigger site_announcements_logged after insert or update of body, send_at or delete on public.site_announcements
  for each row execute function public.site_announcements_logged();

drop function if exists public.post_announcement(text);
create or replace function public.post_announcement(p_body text, p_send_at timestamptz default null, p_season text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  aid uuid;
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can post an announcement.';
  end if;
  if char_length(btrim(coalesce(p_body, ''))) not between 1 and 1000 then
    raise exception 'An announcement is 1 to 1000 characters.';
  end if;
  if p_send_at is not null and (p_send_at <= now() or p_send_at > now() + interval '60 days') then
    raise exception 'Schedule it for later, up to 60 days ahead.';
  end if;
  if p_season is not null and not exists (select 1 from public.site_seasons where key = p_season) then
    raise exception 'That season doesn''t exist.';
  end if;
  insert into public.site_announcements (body, created_by, send_at, season_key)
  values (btrim(p_body), auth.uid(), p_send_at, p_season) returning id into aid;
  return aid;
end;
$$;

-- Changes an announcement's words, and its time while it hasn't gone out.
-- One that has gone out isn't pushed again.
create or replace function public.edit_announcement(p_id uuid, p_body text, p_send_at timestamptz)
returns void language plpgsql security definer set search_path = public as $$
declare
  a public.site_announcements%rowtype;
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can edit an announcement.';
  end if;
  select * into a from public.site_announcements where id = p_id for update;
  if not found then
    raise exception 'That announcement is gone.';
  end if;
  if char_length(btrim(coalesce(p_body, ''))) not between 1 and 1000 then
    raise exception 'An announcement is 1 to 1000 characters.';
  end if;
  if a.pushed_at is not null or coalesce(a.send_at, a.created_at) <= now() then
    if p_send_at is distinct from a.send_at then
      raise exception 'It has gone out already, so only its words can change.';
    end if;
  elsif p_send_at is not null and (p_send_at <= now() or p_send_at > now() + interval '60 days') then
    raise exception 'Schedule it for later, up to 60 days ahead.';
  end if;
  update public.site_announcements set body = btrim(p_body), send_at = p_send_at,
         edited_at = case when coalesce(a.send_at, a.created_at) <= now() then now() else edited_at end
   where id = p_id;
end;
$$;

-- For the sender: announcements whose time has come (in the last day) and
-- not pushed yet, to every member who wants them (a season's only to its
-- players and the commissioners), and the one-member notices; each marked
-- pushed in the same step, so none goes twice.
create or replace function public.announcements_claim()
returns table (announcement_id uuid, body text, author text, user_id uuid, subscriptions jsonb)
language plpgsql security definer set search_path = public as $$
#variable_conflict use_column
begin
  perform pg_advisory_xact_lock(hashtext('pfml.announcements_claim'));
  return query
  with fresh as (
    update public.site_announcements a set pushed_at = now()
     where a.pushed_at is null and coalesce(a.send_at, a.created_at) <= now()
       and coalesce(a.send_at, a.created_at) > now() - interval '1 day'
    returning a.id, a.body, a.created_by, a.season_key),
  notes as (
    update public.site_push_notices n set pushed_at = now()
     where n.pushed_at is null and n.created_at > now() - interval '1 day'
    returning n.id, n.body, n.author, n.user_id, n.kind)
  select f.id, f.body,
         coalesce((select p.name from public.members am join public.players p on p.competitor_id = am.competitor_id
                    where am.user_id = f.created_by), 'A commissioner'),
         m.user_id,
         (select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth)), '[]'::jsonb)
            from public.push_subscriptions s where s.user_id = m.user_id)
    from fresh f cross join public.members m
   where exists (select 1 from public.push_subscriptions s where s.user_id = m.user_id)
     and coalesce((select rs.announcements from public.reminder_settings rs where rs.user_id = m.user_id), true)
     and (f.season_key is null or m.role in ('commissioner', 'admin')
          or exists (select 1 from public.site_season_players sp where sp.season_key = f.season_key and sp.competitor_id = m.competitor_id))
  union all
  select n.id, n.body, n.author, n.user_id,
         (select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth)), '[]'::jsonb)
            from public.push_subscriptions s where s.user_id = n.user_id)
    from notes n
   where exists (select 1 from public.push_subscriptions s where s.user_id = n.user_id)
     and coalesce((select case n.kind when 'nudge_submit' then rs.round_open when 'nudge_vote' then rs.voting else rs.announcements end
                     from public.reminder_settings rs where rs.user_id = n.user_id), true);
end;
$$;

-- ---------------------------------------------------------------- the season's clock, pause-aware

-- No track or ballot goes in, out or changes while a season is paused, by
-- whatever function (scripts and the SQL Editor, signed in as nobody, are
-- left alone). And a player sitting a round out sends no track to it.
create or replace function public.site_writes_allowed()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  rid uuid;
begin
  if tg_op = 'DELETE' then rid := old.round_id; else rid := new.round_id; end if;
  if auth.uid() is not null and public.site_round_paused(rid) then
    raise exception 'The league is paused, so tracks and votes can''t go in until it resumes.';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;
drop trigger if exists site_submissions_paused on public.site_submissions;
create trigger site_submissions_paused before insert or update or delete on public.site_submissions
  for each row execute function public.site_writes_allowed();
drop trigger if exists site_votes_paused on public.site_votes;
create trigger site_votes_paused before insert or update or delete on public.site_votes
  for each row execute function public.site_writes_allowed();

create or replace function public.site_owner_not_sitting_out()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  me text;
begin
  select competitor_id into me from public.members where user_id = new.user_id;
  if public.site_sitting_out(new.round_id, me) then
    raise exception 'You''re sitting this round out. Take that back on the Submit page first.';
  end if;
  -- sending a track takes back an ask that hasn't been answered
  delete from public.site_round_sitouts where round_id = new.round_id and competitor_id = me and status = 'asked';
  return new;
end;
$$;
drop trigger if exists site_owner_not_sitting_out on public.site_submission_owners;
create trigger site_owner_not_sitting_out before insert on public.site_submission_owners
  for each row execute function public.site_owner_not_sitting_out();

-- The times guard, as before, and now: nobody signed in moves a deadline
-- while the season is paused.
create or replace function public.site_rounds_times_guard()
returns trigger language plpgsql set search_path = public as $$
declare
  started boolean;
  subs_closed boolean;
  votes_closed boolean;
begin
  if current_user <> 'authenticated' then
    return new;
  end if;
  if tg_op = 'INSERT' then
    if exists (select 1 from public.site_seasons s where s.key = new.season_key) then
      raise exception 'Add a round to this season from its section on the Commissioner page.';
    end if;
    if new.votes_on_site then
      raise exception 'Only a season set up on the site votes on the site.';
    end if;
    if new.closes_at <= now() then
      raise exception 'The closing time has to be in the future.';
    end if;
    new.opens_at := now();
    new.closed_at := null;
    new.voting_closed_at := null;
    return new;
  end if;

  if (new.opens_at, new.closes_at, new.closed_at, new.voting_closes_at, new.voting_closed_at)
     is distinct from (old.opens_at, old.closes_at, old.closed_at, old.voting_closes_at, old.voting_closed_at)
     and public.site_season_paused(old.season_key) then
    raise exception 'The league is paused. Resume it before changing a deadline.';
  end if;

  started := now() >= old.opens_at;
  if new.opens_at is distinct from old.opens_at then
    if started then
      raise exception 'This round has opened, so its opening time can''t change.';
    end if;
    if new.opens_at <= now() then
      raise exception 'The opening time has to be in the future.';
    end if;
  end if;
  if new.season_key is distinct from old.season_key
     and exists (select 1 from public.site_seasons s where s.key in (old.season_key, new.season_key)) then
    raise exception 'A round can''t move into or out of a season set up on the site.';
  end if;

  subs_closed := old.closed_at is not null or now() >= old.closes_at;
  if subs_closed and (new.closes_at is distinct from old.closes_at or new.closed_at is distinct from old.closed_at) then
    raise exception 'Submissions for this round have closed, so its deadline can''t change.';
  end if;
  if subs_closed and new.season_key is distinct from old.season_key then
    raise exception 'A round can''t move to another season once submissions have closed.';
  end if;
  if new.closes_at is distinct from old.closes_at and new.closes_at <= now() then
    raise exception 'The closing time has to be in the future.';
  end if;
  if new.closed_at is distinct from old.closed_at then
    if not started then
      raise exception 'This round hasn''t opened yet.';
    end if;
    new.closed_at := now();
  end if;

  votes_closed := old.voting_closed_at is not null or (old.voting_closes_at is not null and now() >= old.voting_closes_at);
  if votes_closed and (new.voting_closes_at is distinct from old.voting_closes_at
                       or new.voting_closed_at is distinct from old.voting_closed_at) then
    raise exception 'Voting for this round has closed, so its deadline can''t change.';
  end if;
  if new.voting_closes_at is distinct from old.voting_closes_at and new.voting_closes_at <= now() then
    raise exception 'The voting deadline has to be in the future.';
  end if;
  if new.voting_closed_at is distinct from old.voting_closed_at then
    if subs_closed is false then
      raise exception 'Voting can''t close before submissions do.';
    end if;
    new.voting_closed_at := now();
  end if;
  return new;
end;
$$;

-- Lays out a season's rounds that haven't opened, as before, and now: each
-- with its own days when it has them, and, while the season is paused,
-- none opening before the pause's held end.
create or replace function public.site_season_reschedule(p_season text)
returns void language plpgsql security definer set search_path = public as $$
declare
  s public.site_seasons%rowtype;
  r record;
  prev_vote timestamptz;
  opens timestamptz;
  closes timestamptz;
  held timestamptz;
begin
  select * into s from public.site_seasons where key = p_season;
  if not found then return; end if;
  perform public.site_quiet();
  select public.site_add_days(p.started_at, p.hold_days) into held from public.site_season_pauses p
   where p.season_key = p_season and p.ended_at is null and p.started_at is not null;
  select x.voting_closes_at into prev_vote from public.site_rounds x
   where x.season_key = p_season and x.opens_at <= now() order by x.opens_at desc limit 1;
  for r in select x.id, x.closes_at, coalesce(x.submit_days, s.submit_days) as sd, coalesce(x.vote_days, s.vote_days) as vd
             from public.site_rounds x
            where x.season_key = p_season and x.opens_at > now() order by x.opens_at, x.created_at, x.id loop
    if prev_vote is null then
      closes := r.closes_at;
      opens := greatest(now(), public.site_add_days(closes, -r.sd));
    else
      opens := greatest(now(), prev_vote, held);
      closes := public.site_add_days(opens, r.sd);
    end if;
    prev_vote := public.site_add_days(closes, r.vd);
    update public.site_rounds set opens_at = opens, closes_at = closes, voting_closes_at = prev_vote where id = r.id;
  end loop;
end;
$$;

-- Speedy's shift, as before, made quietly.
create or replace function public.site_season_shift(p_season text, p_by interval)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.site_quiet();
  update public.site_rounds
     set opens_at = greatest(now(), opens_at - p_by), closes_at = closes_at - p_by, voting_closes_at = voting_closes_at - p_by
   where season_key = p_season and opens_at > now();
end;
$$;

-- Accelerated and Speedy, as before, and now: never while the season is
-- paused, and never waiting on someone sitting the round out.
create or replace function public.site_round_finish_early(p_round uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  r public.site_rounds%rowtype;
  s public.site_seasons%rowtype;
  saved interval;
begin
  select * into r from public.site_rounds where id = p_round for update;
  select * into s from public.site_seasons where key = r.season_key;
  if not found or s.timing = 'steady' or public.site_season_paused(s.key) then return; end if;
  perform public.site_quiet();
  if public.site_round_phase(p_round) = 'submitting' then
    if not exists (select 1 from public.site_season_players p join public.members m on m.competitor_id = p.competitor_id
                    where p.season_key = s.key and public.site_round_role(p_round, p.competitor_id) = 'dj'
                      and not public.site_sitting_out(p_round, p.competitor_id))
       or exists (select 1 from public.site_season_players p join public.members m on m.competitor_id = p.competitor_id
                   where p.season_key = s.key and public.site_round_role(p_round, p.competitor_id) = 'dj'
                     and not public.site_sitting_out(p_round, p.competitor_id)
                     and (select count(*) from public.site_submission_owners o
                           where o.round_id = p_round and o.user_id = m.user_id) < r.songs_per_round) then
      return;
    end if;
    saved := r.closes_at - now();
    update public.site_rounds set closed_at = now() where id = p_round;
    if s.timing = 'speedy' then
      -- voting keeps its full length, so its deadline must not fall before
      -- the old submission deadline: that deadline becomes now too
      update public.site_rounds set closes_at = now(), voting_closes_at = voting_closes_at - saved where id = p_round;
      perform public.site_season_shift(s.key, saved);
    end if;
  elsif public.site_round_phase(p_round) = 'voting' then
    if exists (select 1 from public.site_submission_owners o
                where o.round_id = p_round
                  and not exists (select 1 from public.site_votes v where v.round_id = p_round and v.user_id = o.user_id))
       or exists (select 1 from public.site_season_players p join public.members m on m.competitor_id = p.competitor_id
                   where p.season_key = s.key and public.site_round_role(p_round, p.competitor_id) = 'spectator'
                     and not public.site_sitting_out(p_round, p.competitor_id)
                     and not exists (select 1 from public.site_votes v where v.round_id = p_round and v.user_id = m.user_id)) then
      return;
    end if;
    saved := r.voting_closes_at - now();
    update public.site_rounds set voting_closed_at = now() where id = p_round;
    if s.timing = 'speedy' then
      perform public.site_season_shift(s.key, saved);
    end if;
  end if;
end;
$$;

-- The reminder finder, as before, and now: nothing for a paused season,
-- and nothing to anyone sitting the round out.
create or replace function public.reminders_claim(p_channels text[])
returns table (round_id uuid, kind text, user_id uuid, channel text, round_name text,
               closes_at timestamptz, email text, subscriptions jsonb)
language sql security definer set search_path = public as $$
  with rounds as (
    select r.*, public.site_round_phase(r.id) as phase,
           coalesce(r.closed_at, r.closes_at) as voting_opened
      from public.site_rounds r
     where not public.site_season_paused(r.season_key)),
  targets as (
    select r.id as round_id, 'round_open'::text as kind, m.user_id
      from rounds r cross join public.members m
     where r.phase = 'submitting' and r.opens_at > now() - interval '6 hours'
       and public.site_round_role(r.id, m.competitor_id) = 'dj'
       and not public.site_sitting_out(r.id, m.competitor_id)
    union all
    select r.id, 'playlist_ready', m.user_id
      from rounds r cross join public.members m
     where r.playlists_built_at is not null and r.playlists_built_at > now() - interval '12 hours'
    union all
    select r.id, k.kind, w.user_id
      from rounds r
      cross join lateral (
        select t.kind from (values
            ('vote_halfway', r.voting_opened + (r.voting_closes_at - r.voting_opened) / 2),
            ('vote_5h', r.voting_closes_at - interval '5 hours'),
            ('vote_2h', r.voting_closes_at - interval '2 hours'),
            ('vote_1h', r.voting_closes_at - interval '1 hour')) as t(kind, due)
         where t.due <= now() and t.due >= r.voting_opened
         order by t.due desc limit 1) k
      join (select o.round_id, o.user_id from public.site_submission_owners o
            union
            select x.id, m.user_id from public.site_rounds x
              join public.site_season_players p on p.season_key = x.season_key
              join public.members m on m.competitor_id = p.competitor_id
             where public.site_round_role(x.id, p.competitor_id) = 'spectator'
               and not public.site_sitting_out(x.id, p.competitor_id)) w on w.round_id = r.id
     where r.phase = 'voting'
       and not exists (select 1 from public.site_votes v where v.round_id = r.id and v.user_id = w.user_id)),
  -- only the kinds the member wants (all, unless they turned one off)
  chosen as (
    select t.* from targets t
     where coalesce((select case when t.kind = 'round_open' then rs.round_open
                                 when t.kind = 'playlist_ready' then rs.playlist_ready
                                 else rs.voting end
                       from public.reminder_settings rs where rs.user_id = t.user_id), true)),
  wanted as (
    select t.round_id, t.kind, t.user_id, 'push'::text as channel from chosen t
     where 'push' = any(p_channels)
       and exists (select 1 from public.push_subscriptions s where s.user_id = t.user_id)
    union all
    select t.round_id, t.kind, t.user_id, 'email' from chosen t
     where 'email' = any(p_channels)
       and coalesce((select rs.email_on from public.reminder_settings rs where rs.user_id = t.user_id), true)
       and exists (select 1 from auth.users u where u.id = t.user_id and u.email is not null)),
  claimed as (
    insert into public.reminders_sent (round_id, kind, user_id, channel)
    select w.round_id, w.kind, w.user_id, w.channel from wanted w
    on conflict do nothing
    returning reminders_sent.round_id, reminders_sent.kind, reminders_sent.user_id, reminders_sent.channel)
  select c.round_id, c.kind, c.user_id, c.channel,
         case when public.site_hides_from(c.round_id, c.user_id, 'prompt')
              then coalesce((select s.name || ', ' from public.site_seasons s where s.key = r.season_key), '')
                   || public.site_round_public_name(r.id)
              else r.name end,
         case when c.kind like 'vote%' then r.voting_closes_at else r.closes_at end,
         case when c.channel = 'email' then (select u.email from auth.users u where u.id = c.user_id) end,
         case when c.channel = 'push' then (
           select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth)), '[]'::jsonb)
             from public.push_subscriptions s where s.user_id = c.user_id) end
    from claimed c join public.site_rounds r on r.id = c.round_id;
$$;

-- Reorders a round that hasn't opened, as before, and now logged.
create or replace function public.move_site_season_round(p_round uuid, p_earlier boolean)
returns void language plpgsql security definer set search_path = public as $$
declare
  r public.site_rounds%rowtype;
  o public.site_rounds%rowtype;
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can reorder rounds.';
  end if;
  select * into r from public.site_rounds where id = p_round;
  if not found or not exists (select 1 from public.site_seasons s where s.key = r.season_key) then
    raise exception 'That round isn''t in a season set up on the site.';
  end if;
  if now() >= r.opens_at then
    raise exception 'Only a round that hasn''t opened can move.';
  end if;
  if p_earlier then
    select * into o from public.site_rounds x where x.season_key = r.season_key and x.opens_at < r.opens_at
     order by x.opens_at desc limit 1;
  else
    select * into o from public.site_rounds x where x.season_key = r.season_key and x.opens_at > r.opens_at
     order by x.opens_at limit 1;
  end if;
  if not found or now() >= o.opens_at then
    raise exception 'That round can''t move that way.';
  end if;
  perform public.site_log('Moved "' || r.name || '" ' || case when p_earlier then 'earlier' else 'later' end,
                          r.season_key, p_round, auth.uid());
  perform public.site_quiet();
  update public.site_rounds set opens_at = o.opens_at, closes_at = o.closes_at, voting_closes_at = o.voting_closes_at
   where id = r.id;
  update public.site_rounds set opens_at = r.opens_at, closes_at = r.closes_at, voting_closes_at = r.voting_closes_at
   where id = o.id;
  perform public.site_season_reschedule(r.season_key);
end;
$$;

-- The rounds for the pages, as before, and now: whether the round's season
-- is paused and until when, the round's own days, and who's sitting it out.
create or replace function public.site_rounds_list()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x.row order by x.opens_at desc), '[]'::jsonb)
    from (
      select r.opens_at, jsonb_build_object(
        'id', r.id, 'season_key', r.season_key,
        'name', case when h.prompt then public.site_round_public_name(r.id) else r.name end,
        'prompt', case when h.prompt then '' else r.prompt end,
        'prompt_hidden', h.prompt, 'prompter_hidden', h.prompter,
        'hide_prompt', r.hide_prompt, 'hide_prompter', r.hide_prompter,
        'opens_at', r.opens_at, 'closes_at', r.closes_at, 'closed_at', r.closed_at, 'created_at', r.created_at,
        'spotify_playlist', r.spotify_playlist, 'youtube_playlist', r.youtube_playlist,
        'votes_on_site', r.votes_on_site, 'voting_closes_at', r.voting_closes_at, 'voting_closed_at', r.voting_closed_at,
        'point_budget', r.point_budget, 'max_per_track', r.max_per_track, 'nonvoters_keep_points', r.nonvoters_keep_points,
        'songs_per_round', r.songs_per_round, 'downvotes', r.downvotes, 'max_down_per_track', r.max_down_per_track,
        'services', r.services, 'repeat_rule', r.repeat_rule,
        'submit_days', r.submit_days, 'vote_days', r.vote_days,
        'paused', public.site_season_paused(r.season_key),
        'paused_until', (select p.resume_at from public.site_season_pauses p
                          where p.season_key = r.season_key and p.ended_at is null),
        'site_round_sitouts', coalesce((
          select jsonb_agg(jsonb_build_object('competitor_id', o.competitor_id, 'status', o.status) order by o.competitor_id)
            from public.site_round_sitouts o where o.round_id = r.id), '[]'::jsonb),
        'site_round_prompters', case when h.prompter then '[]'::jsonb else coalesce((
          select jsonb_agg(jsonb_build_object('competitor_id', p.competitor_id) order by p.competitor_id)
            from public.site_round_prompters p where p.round_id = r.id), '[]'::jsonb) end,
        'site_round_roles', coalesce((
          select jsonb_agg(jsonb_build_object('competitor_id', o.competitor_id, 'role', o.role) order by o.competitor_id)
            from public.site_round_roles o where o.round_id = r.id), '[]'::jsonb)) as row
        from (select * from public.site_rounds order by opens_at desc limit 100) r
        cross join lateral (select public.site_hides_from(r.id, auth.uid(), 'prompt') as prompt,
                                   public.site_hides_from(r.id, auth.uid(), 'prompter') as prompter) h
       where public.is_member()) x;
$$;

-- ---------------------------------------------------------------- who can call what

-- inner workings: no one calls them directly
revoke all on function public.site_when(timestamptz) from public, anon, authenticated;
revoke all on function public.site_round_label(uuid) from public, anon, authenticated;
revoke all on function public.site_quiet() from public, anon, authenticated;
revoke all on function public.site_is_quiet() from public, anon, authenticated;
revoke all on function public.site_log(text, text, uuid, uuid) from public, anon, authenticated;
revoke all on function public.site_log_by_commissioner(text, text, uuid) from public, anon, authenticated;
revoke all on function public.site_rounds_logged() from public, anon, authenticated;
revoke all on function public.site_seasons_logged() from public, anon, authenticated;
revoke all on function public.site_season_players_logged() from public, anon, authenticated;
revoke all on function public.site_round_people_logged() from public, anon, authenticated;
revoke all on function public.site_members_logged() from public, anon, authenticated;
revoke all on function public.site_players_logged() from public, anon, authenticated;
revoke all on function public.site_announcements_logged() from public, anon, authenticated;
revoke all on function public.site_author(uuid) from public, anon, authenticated;
revoke all on function public.site_notify(uuid, text, text, text) from public, anon, authenticated;
revoke all on function public.site_notify_commissioners(text, text, text) from public, anon, authenticated;
revoke all on function public.site_sitting_out(uuid, text) from public, anon, authenticated;
revoke all on function public.site_days_until(timestamptz, timestamptz) from public, anon, authenticated;
revoke all on function public.site_pause_move(text, timestamptz, int) from public, anon, authenticated;
revoke all on function public.site_pause_announce(uuid, text) from public, anon, authenticated;
revoke all on function public.site_pause_begin(uuid, timestamptz, uuid) from public, anon, authenticated;
revoke all on function public.site_pause_end(uuid, timestamptz, uuid) from public, anon, authenticated;
revoke all on function public.site_round_winners(uuid) from public, anon, authenticated;
revoke all on function public.site_rotation_tick() from public, anon, authenticated;
revoke all on function public.site_pause_tick() from public, anon, authenticated;
revoke all on function public.site_round_waiting(uuid) from public, anon, authenticated;
revoke all on function public.site_writes_allowed() from public, anon, authenticated;
revoke all on function public.site_owner_not_sitting_out() from public, anon, authenticated;
revoke all on function public.site_season_reschedule(text) from public, anon, authenticated;
revoke all on function public.site_season_shift(text, interval) from public, anon, authenticated;
revoke all on function public.site_round_finish_early(uuid) from public, anon, authenticated;
revoke all on function public.reminders_claim(text[]) from public, anon, authenticated;
revoke all on function public.announcements_claim() from public, anon, authenticated;

-- what the pages call (each checks who's asking)
-- whether a season is paused is no secret, and the times guard (which
-- runs as the member) asks it
revoke all on function public.site_season_paused(text) from public, anon;
grant execute on function public.site_season_paused(text) to authenticated;
revoke all on function public.site_round_paused(uuid) from public, anon;
grant execute on function public.site_round_paused(uuid) to authenticated;
revoke all on function public.site_activity_list(bigint, int) from public, anon;
grant execute on function public.site_activity_list(bigint, int) to authenticated;
revoke all on function public.my_prompt_turns() from public, anon;
grant execute on function public.my_prompt_turns() to authenticated;
revoke all on function public.send_prompt_turn(uuid, text, text) from public, anon;
grant execute on function public.send_prompt_turn(uuid, text, text) to authenticated;
revoke all on function public.site_prompt_turns_list() from public, anon;
grant execute on function public.site_prompt_turns_list() to authenticated;
revoke all on function public.decide_prompt_turn(uuid, text, text) from public, anon;
grant execute on function public.decide_prompt_turn(uuid, text, text) to authenticated;
revoke all on function public.set_site_season_rotation(text, boolean) from public, anon;
grant execute on function public.set_site_season_rotation(text, boolean) to authenticated;
revoke all on function public.pause_season(text, timestamptz, uuid, timestamptz, text) from public, anon;
grant execute on function public.pause_season(text, timestamptz, uuid, timestamptz, text) to authenticated;
revoke all on function public.set_pause_resume(text, timestamptz) from public, anon;
grant execute on function public.set_pause_resume(text, timestamptz) to authenticated;
revoke all on function public.resume_season(text) from public, anon;
grant execute on function public.resume_season(text) to authenticated;
revoke all on function public.site_pauses() from public, anon;
grant execute on function public.site_pauses() to authenticated;
revoke all on function public.extend_site_round(uuid, int, int) from public, anon;
grant execute on function public.extend_site_round(uuid, int, int) to authenticated;
revoke all on function public.site_round_status(uuid) from public, anon;
grant execute on function public.site_round_status(uuid) to authenticated;
revoke all on function public.nudge_round(uuid) from public, anon;
grant execute on function public.nudge_round(uuid) to authenticated;
revoke all on function public.site_round_last_nudge(uuid) from public, anon;
grant execute on function public.site_round_last_nudge(uuid) to authenticated;
revoke all on function public.ask_sit_out(uuid, boolean) from public, anon;
grant execute on function public.ask_sit_out(uuid, boolean) to authenticated;
revoke all on function public.decide_sit_out(uuid, text, boolean) from public, anon;
grant execute on function public.decide_sit_out(uuid, text, boolean) to authenticated;
revoke all on function public.set_site_round_days(uuid, int, int) from public, anon;
grant execute on function public.set_site_round_days(uuid, int, int) to authenticated;
revoke all on function public.create_invite(text) from public, anon;
grant execute on function public.create_invite(text) to authenticated;
revoke all on function public.post_announcement(text, timestamptz, text) from public, anon;
grant execute on function public.post_announcement(text, timestamptz, text) to authenticated;
revoke all on function public.edit_announcement(uuid, text, timestamptz) from public, anon;
grant execute on function public.edit_announcement(uuid, text, timestamptz) to authenticated;
revoke all on function public.move_site_season_round(uuid, boolean) from public, anon;
grant execute on function public.move_site_season_round(uuid, boolean) to authenticated;
revoke all on function public.site_rounds_list() from public, anon;
grant execute on function public.site_rounds_list() to authenticated;

-- The minute timer for pauses and prompt turns (pg_cron is on: the
-- reminders' five-minute timer runs on it). To stop it:
-- select cron.unschedule('pfml-pauses');
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('pfml-pauses', '* * * * *', 'select public.site_pause_tick()');
  end if;
end
$cron$;

-- ---------------------------------------------------------------- the live room
-- One room at /tt where members take turns DJing, live (README, The live
-- room). The same as supabase/migrations/2026-11-25_live_room.sql.

-- ---------------------------------------------------------------- tables

-- A member's own tracks: their library, and, for the ones with a place
-- (queue_pos), their queue, top first. Only the functions below touch it.
create table if not exists public.room_tracks (
  id        uuid primary key default gen_random_uuid(),
  user_id   uuid not null references auth.users (id) on delete cascade,
  platform  text not null check (platform in ('youtube', 'soundcloud')),
  track     text not null check (
    (platform = 'youtube'    and track ~ '^[A-Za-z0-9_-]{11}$') or
    (platform = 'soundcloud' and track ~ '^[a-z0-9_-]{1,100}/[a-z0-9_-]{1,200}$')),
  title     text not null check (char_length(btrim(title)) between 1 and 300),
  artist    text not null default '' check (char_length(artist) <= 200),
  seconds   int check (seconds between 1 and 3600),      -- null: not measured yet
  queue_pos int,
  added_at  timestamptz not null default now(),
  unique (user_id, platform, track)
);
create index if not exists room_tracks_queue on public.room_tracks (user_id, queue_pos);

-- Every track the room has played, the one playing included (ended_at
-- null). It keeps its own copy of the track, so a DJ changing their library
-- changes nothing here.
create table if not exists public.room_plays (
  id           bigint generated always as identity primary key,
  user_id      uuid references auth.users (id) on delete set null,
  platform     text not null,
  track        text not null,
  title        text not null,
  artist       text not null default '',
  seconds      int,                       -- null until a player has measured it
  length_known boolean not null default false,
  started_at   timestamptz not null default now(),
  ended_at     timestamptz,
  skipped_by   uuid references auth.users (id) on delete set null
);
create index if not exists room_plays_recent on public.room_plays (id desc);

-- The one room. version goes up whenever anything members see changes;
-- pages listen for that. last_seq is the turn that played last, so the
-- rotation knows who's next.
create table if not exists public.room_state (
  id         smallint primary key default 1 check (id = 1),
  version    bigint not null default 0,
  chat_epoch int not null default 0,      -- goes up when a message is removed, so pages reload the chat
  play_id    bigint references public.room_plays (id) on delete set null,
  last_seq   bigint not null default 0
);
insert into public.room_state (id) values (1) on conflict (id) do nothing;

-- Who's on the decks, in the order they stepped up (seq).
create table if not exists public.room_djs (
  user_id   uuid primary key references auth.users (id) on delete cascade,
  seq       bigint generated always as identity,
  joined_at timestamptz not null default now()
);

-- Who's in the room: a page says so every 20 seconds, and 90 seconds of
-- silence means they've gone.
create table if not exists public.room_presence (
  user_id   uuid primary key references auth.users (id) on delete cascade,
  last_seen timestamptz not null default now()
);

create table if not exists public.room_votes (
  play_id bigint not null references public.room_plays (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  vote    smallint not null check (vote in (1, -1)),
  primary key (play_id, user_id)
);

-- The chat, kept for good, so anyone coming in can read back.
create table if not exists public.room_messages (
  id         bigint generated always as identity primary key,
  user_id    uuid references auth.users (id) on delete set null,
  body       text not null check (char_length(btrim(body)) between 1 and 280),
  created_at timestamptz not null default now(),
  removed_at timestamptz,
  removed_by uuid references auth.users (id) on delete set null
);
create index if not exists room_messages_user on public.room_messages (user_id, created_at desc);

alter table public.room_tracks   enable row level security;
alter table public.room_plays    enable row level security;
alter table public.room_state    enable row level security;
alter table public.room_djs      enable row level security;
alter table public.room_presence enable row level security;
alter table public.room_votes    enable row level security;
alter table public.room_messages enable row level security;
revoke all on table public.room_tracks   from anon, authenticated;
revoke all on table public.room_plays    from anon, authenticated;
revoke all on table public.room_state    from anon, authenticated;
revoke all on table public.room_djs      from anon, authenticated;
revoke all on table public.room_presence from anon, authenticated;
revoke all on table public.room_votes    from anon, authenticated;
revoke all on table public.room_messages from anon, authenticated;

-- Members read room_state, and nothing else directly: it's the one row
-- pages listen to (Realtime tells a page only about rows it may read), and
-- it says only that something changed.
drop policy if exists "members read the room" on public.room_state;
create policy "members read the room" on public.room_state
  for select to authenticated using (public.is_member());
grant select on table public.room_state to authenticated;

-- Realtime sends changes of the tables in this publication. A database
-- without it (a local one) just goes without; pages fall back to asking
-- every few seconds.
do $realtime$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables
                      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'room_state') then
    alter publication supabase_realtime add table public.room_state;
  end if;
end
$realtime$;

-- ---------------------------------------------------------------- inner workings

create or replace function public.room_bump()
returns void language sql security definer set search_path = public as $$
  update public.room_state set version = version + 1 where id = 1;
$$;

-- A member's player id, for the pages (which know members by it).
create or replace function public.room_who(p_user uuid)
returns text language sql stable security definer set search_path = public as $$
  select m.competitor_id from public.members m where m.user_id = p_user;
$$;

-- Marks the caller as here now. True when they weren't a moment ago.
create or replace function public.room_touch()
returns boolean language plpgsql security definer set search_path = public as $$
declare
  fresh boolean;
begin
  fresh := not exists (select 1 from public.room_presence where user_id = auth.uid());
  insert into public.room_presence (user_id, last_seen) values (auth.uid(), now())
  on conflict (user_id) do update set last_seen = now();
  return fresh;
end;
$$;

-- Starts the next DJ's top track; with nobody on the decks, the room goes
-- quiet. The caller holds room_state's row. A DJ whose turn comes with an
-- empty queue is off the decks. The track that starts moves to the bottom
-- of its DJ's queue (the user's call, 2026-11-25), so a queue never runs
-- dry by being played.
create or replace function public.room_start_next()
returns void language plpgsql security definer set search_path = public as $$
declare
  last bigint;
  d public.room_djs%rowtype;
  t public.room_tracks%rowtype;
  pid bigint;
begin
  select last_seq into last from public.room_state where id = 1;
  loop
    select * into d from public.room_djs where seq > last order by seq limit 1;
    if not found then
      select * into d from public.room_djs order by seq limit 1;
    end if;
    if not found then
      update public.room_state set play_id = null where id = 1;
      return;
    end if;
    select * into t from public.room_tracks
     where user_id = d.user_id and queue_pos is not null order by queue_pos, added_at limit 1;
    if not found then
      delete from public.room_djs where user_id = d.user_id;
      continue;
    end if;
    insert into public.room_plays (user_id, platform, track, title, artist, seconds, length_known)
    values (d.user_id, t.platform, t.track, t.title, t.artist, t.seconds, t.seconds is not null)
    returning id into pid;
    update public.room_tracks
       set queue_pos = (select coalesce(max(x.queue_pos), 0) + 1 from public.room_tracks x where x.user_id = d.user_id)
     where id = t.id;
    update public.room_state set play_id = pid, last_seq = d.seq where id = 1;
    return;
  end loop;
end;
$$;

-- Moves the room along, when there's something to move: a track whose
-- time is up ends and the next DJ's starts; anyone silent for 90 seconds
-- has left the room and the decks. A track of unknown length gets 10
-- minutes until a player measures it. Looks first, and takes the room's
-- lock only when there's work.
create or replace function public.room_advance()
returns void language plpgsql security definer set search_path = public as $$
declare
  s public.room_state%rowtype;
  p public.room_plays%rowtype;
begin
  select * into s from public.room_state where id = 1;
  select * into p from public.room_plays where id = s.play_id;
  if not exists (select 1 from public.room_presence where last_seen <= now() - interval '90 seconds')
     and ((s.play_id is not null and now() < p.started_at + make_interval(secs => coalesce(p.seconds, 600)))
          or (s.play_id is null and not exists (select 1 from public.room_djs))) then
    return;
  end if;

  select * into s from public.room_state where id = 1 for update;
  delete from public.room_presence where last_seen <= now() - interval '90 seconds';
  delete from public.room_djs d where not exists (select 1 from public.room_presence x where x.user_id = d.user_id);
  if s.play_id is not null then
    select * into p from public.room_plays where id = s.play_id;
    if now() >= p.started_at + make_interval(secs => coalesce(p.seconds, 600)) then
      update public.room_plays set ended_at = p.started_at + make_interval(secs => coalesce(p.seconds, 600)) where id = p.id;
      update public.room_state set play_id = null where id = 1;
      s.play_id := null;
    end if;
  end if;
  if s.play_id is null then
    perform public.room_start_next();
  end if;
  perform public.room_bump();
end;
$$;

-- ---------------------------------------------------------------- what the page calls

-- "I'm here", and everything the room page shows: the time on the
-- database's clock (pages sync their players to it), what's playing, the
-- decks in turn order, the crowd, and the chat: the last 200 messages, or
-- (p_after) only the ones after that id.
create or replace function public.room_here(p_after bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  fresh boolean;
  s public.room_state%rowtype;
  p public.room_plays%rowtype;
begin
  if not public.is_member() then
    raise exception 'Only league members can come into the room.';
  end if;
  fresh := public.room_touch();
  perform public.room_advance();
  if fresh then
    perform public.room_bump();
  end if;
  select * into s from public.room_state where id = 1;
  select * into p from public.room_plays where id = s.play_id;
  return jsonb_build_object(
    'now', now(),
    'version', s.version,
    'chat_epoch', s.chat_epoch,
    'play', case when p.id is null then null else jsonb_build_object(
      'id', p.id, 'dj', public.room_who(p.user_id), 'platform', p.platform, 'track', p.track,
      'title', p.title, 'artist', p.artist, 'seconds', p.seconds, 'length_known', p.length_known,
      'started_at', p.started_at,
      'awesome', coalesce((select jsonb_agg(public.room_who(v.user_id) order by public.room_who(v.user_id))
                             from public.room_votes v where v.play_id = p.id and v.vote = 1), '[]'::jsonb),
      'lame', (select count(*) from public.room_votes v where v.play_id = p.id and v.vote = -1),
      'my_vote', coalesce((select v.vote from public.room_votes v where v.play_id = p.id and v.user_id = uid), 0)) end,
    'djs', coalesce((select jsonb_agg(public.room_who(d.user_id) order by d.seq) from public.room_djs d), '[]'::jsonb),
    'crowd', coalesce((select jsonb_agg(public.room_who(x.user_id) order by public.room_who(x.user_id))
                         from public.room_presence x), '[]'::jsonb),
    'messages', coalesce((
      select jsonb_agg(jsonb_build_object('id', m.id, 'who', public.room_who(m.user_id), 'body', m.body, 'at', m.created_at)
                       order by m.id)
        from (select * from public.room_messages x
               where x.removed_at is null and (p_after is null or x.id > p_after)
               order by x.id desc limit 200) m), '[]'::jsonb));
end;
$$;

-- Leaving: off the decks and out of the crowd at once (a page says so as
-- it closes; one that can't is noticed after 90 seconds).
create or replace function public.room_leave()
returns void language plpgsql security definer set search_path = public as $$
begin
  delete from public.room_djs where user_id = auth.uid();
  delete from public.room_presence where user_id = auth.uid();
  if found then
    perform public.room_bump();
  end if;
end;
$$;

-- Stepping up to DJ: onto the end of the rotation. It needs a track in
-- the caller's queue. With nobody playing, theirs starts.
create or replace function public.room_step_up()
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_member() then
    raise exception 'Only league members can DJ.';
  end if;
  if not exists (select 1 from public.room_tracks where user_id = auth.uid() and queue_pos is not null) then
    raise exception 'Put a track in your queue first.';
  end if;
  perform public.room_touch();
  insert into public.room_djs (user_id) values (auth.uid()) on conflict (user_id) do nothing;
  perform public.room_advance();
  perform public.room_bump();
end;
$$;

-- Stepping down. A track of theirs that's playing plays on to its end.
create or replace function public.room_step_down()
returns void language plpgsql security definer set search_path = public as $$
begin
  delete from public.room_djs where user_id = auth.uid();
  if found then
    perform public.room_bump();
  end if;
end;
$$;

-- Skipping what's playing: only the DJ playing it, the admin or a
-- commissioner (the user's call, 2026-11-25: Lame votes never skip).
create or replace function public.room_skip()
returns void language plpgsql security definer set search_path = public as $$
declare
  s public.room_state%rowtype;
  p public.room_plays%rowtype;
begin
  if not public.is_member() then
    raise exception 'Only league members can do that.';
  end if;
  select * into s from public.room_state where id = 1 for update;
  select * into p from public.room_plays where id = s.play_id;
  if not found then
    raise exception 'Nothing is playing.';
  end if;
  if p.user_id is distinct from auth.uid() and not public.is_commissioner() then
    raise exception 'Only the DJ playing, the admin or a commissioner can skip a track.';
  end if;
  update public.room_plays set ended_at = now(), skipped_by = auth.uid() where id = p.id;
  update public.room_state set play_id = null where id = 1;
  if p.user_id is distinct from auth.uid() then
    perform public.site_log('Skipped "' || left(p.title, 80) || '" in the live room', null, null, auth.uid());
  end if;
  perform public.room_start_next();
  perform public.room_bump();
end;
$$;

-- The admin or a commissioner takes someone off the decks.
create or replace function public.room_remove_dj(p_competitor text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can take someone off the decks.';
  end if;
  delete from public.room_djs where user_id = (select m.user_id from public.members m where m.competitor_id = p_competitor);
  if found then
    perform public.site_log('Took ' || (select pl.name from public.players pl where pl.competitor_id = p_competitor)
                            || ' off the decks in the live room', null, null, auth.uid());
    perform public.room_bump();
  end if;
end;
$$;

-- Awesome (1), Lame (-1), or taking it back (0), on what's playing. Never
-- on your own track. It skips nothing.
create or replace function public.room_vote(p_vote int)
returns void language plpgsql security definer set search_path = public as $$
declare
  p public.room_plays%rowtype;
begin
  if not public.is_member() then
    raise exception 'Only league members can vote.';
  end if;
  if p_vote is null or p_vote not in (1, 0, -1) then
    raise exception 'That isn''t a vote.';
  end if;
  select pl.* into p from public.room_state s join public.room_plays pl on pl.id = s.play_id where s.id = 1;
  if not found then
    raise exception 'Nothing is playing.';
  end if;
  if p.user_id = auth.uid() then
    raise exception 'You can''t vote on your own track.';
  end if;
  if p_vote = 0 then
    delete from public.room_votes where play_id = p.id and user_id = auth.uid();
  else
    insert into public.room_votes (play_id, user_id, vote) values (p.id, auth.uid(), p_vote)
    on conflict (play_id, user_id) do update set vote = excluded.vote;
  end if;
  perform public.room_bump();
end;
$$;

-- A player measured the playing track's real length (a pasted link comes
-- with none). Only while it's unknown, and from the DJ's own page, or
-- anyone's once the DJ has left. Their library remembers it.
create or replace function public.room_set_length(p_play bigint, p_seconds int)
returns void language plpgsql security definer set search_path = public as $$
declare
  p public.room_plays%rowtype;
begin
  if not public.is_member() then
    raise exception 'Only league members can do that.';
  end if;
  if p_seconds is null or p_seconds not between 1 and 3600 then
    raise exception 'A track runs from a second to an hour.';
  end if;
  select pl.* into p from public.room_state s join public.room_plays pl on pl.id = s.play_id where s.id = 1 and pl.id = p_play;
  if not found or p.length_known then
    return;
  end if;
  if p.user_id is distinct from auth.uid()
     and exists (select 1 from public.room_presence x where x.user_id = p.user_id) then
    return;
  end if;
  update public.room_plays set seconds = p_seconds, length_known = true where id = p.id;
  update public.room_tracks set seconds = p_seconds
   where user_id = p.user_id and platform = p.platform and track = p.track and seconds is null;
  perform public.room_bump();
end;
$$;

-- A chat message: up to 280 characters, and at most 20 a minute each.
create or replace function public.room_say(p_body text)
returns bigint language plpgsql security definer set search_path = public as $$
declare
  mid bigint;
begin
  if not public.is_member() then
    raise exception 'Only league members can chat.';
  end if;
  if char_length(btrim(coalesce(p_body, ''))) not between 1 and 280 then
    raise exception 'A message is 1 to 280 characters.';
  end if;
  if (select count(*) from public.room_messages
       where user_id = auth.uid() and created_at > now() - interval '1 minute') >= 20 then
    raise exception 'That''s a lot of messages. Give it a minute.';
  end if;
  insert into public.room_messages (user_id, body) values (auth.uid(), btrim(p_body)) returning id into mid;
  perform public.room_bump();
  return mid;
end;
$$;

-- Removing a message: its writer, or the admin.
create or replace function public.room_remove_message(p_id bigint)
returns void language plpgsql security definer set search_path = public as $$
declare
  m public.room_messages%rowtype;
begin
  select * into m from public.room_messages where id = p_id and removed_at is null;
  if not found then
    return;
  end if;
  if m.user_id is distinct from auth.uid() and not public.is_admin() then
    raise exception 'Only its writer or the admin can remove a message.';
  end if;
  update public.room_messages set removed_at = now(), removed_by = auth.uid() where id = p_id;
  if m.user_id is distinct from auth.uid() then
    perform public.site_log('Removed a message in the live room', null, null, auth.uid());
  end if;
  update public.room_state set chat_epoch = chat_epoch + 1 where id = 1;
  perform public.room_bump();
end;
$$;

-- The last 20 tracks the room finished, newest first, for Recently played.
create or replace function public.room_recent()
returns table (id bigint, dj text, platform text, track text, title text, artist text, seconds int,
               started_at timestamptz, awesome int, lame int, skipped boolean)
language sql stable security definer set search_path = public as $$
  select p.id, public.room_who(p.user_id), p.platform, p.track, p.title, p.artist, p.seconds, p.started_at,
         (select count(*)::int from public.room_votes v where v.play_id = p.id and v.vote = 1),
         (select count(*)::int from public.room_votes v where v.play_id = p.id and v.vote = -1),
         p.skipped_by is not null
    from public.room_plays p
   where p.ended_at is not null and public.is_member()
   order by p.id desc limit 20;
$$;

-- ---- a member's library and queue

create or replace function public.room_library()
returns table (id uuid, platform text, track text, title text, artist text, seconds int, queue_pos int)
language sql stable security definer set search_path = public as $$
  select t.id, t.platform, t.track, t.title, t.artist, t.seconds, t.queue_pos
    from public.room_tracks t
   where t.user_id = auth.uid() and public.is_member()
   order by t.queue_pos nulls last, t.added_at desc;
$$;

-- Adds a track to the caller's library (up to 500), and, with p_queue, to
-- the bottom of their queue. One already there keeps its place.
create or replace function public.room_library_add(p_platform text, p_track text, p_title text, p_artist text,
                                                   p_seconds int, p_queue boolean)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  tid uuid;
begin
  if not public.is_member() then
    raise exception 'Only league members have a library.';
  end if;
  if p_platform is null or p_platform not in ('youtube', 'soundcloud') then
    raise exception 'The room plays YouTube and SoundCloud.';
  end if;
  if (p_platform = 'youtube' and coalesce(p_track, '') !~ '^[A-Za-z0-9_-]{11}$')
     or (p_platform = 'soundcloud' and coalesce(p_track, '') !~ '^[a-z0-9_-]{1,100}/[a-z0-9_-]{1,200}$') then
    raise exception 'That isn''t a track the room can play.';
  end if;
  if char_length(btrim(coalesce(p_title, ''))) not between 1 and 300 then
    raise exception 'The track needs a title.';
  end if;
  if (select count(*) from public.room_tracks where user_id = auth.uid()) >= 500
     and not exists (select 1 from public.room_tracks where user_id = auth.uid() and platform = p_platform and track = p_track) then
    raise exception 'A library holds 500 tracks. Remove one first.';
  end if;
  insert into public.room_tracks (user_id, platform, track, title, artist, seconds)
  values (auth.uid(), p_platform, p_track, btrim(p_title), left(btrim(coalesce(p_artist, '')), 200),
          case when p_seconds between 1 and 3600 then p_seconds end)
  on conflict (user_id, platform, track) do update set title = excluded.title, artist = excluded.artist,
     seconds = coalesce(excluded.seconds, public.room_tracks.seconds)
  returning id into tid;
  if coalesce(p_queue, false) then
    update public.room_tracks
       set queue_pos = (select coalesce(max(x.queue_pos), 0) + 1 from public.room_tracks x where x.user_id = auth.uid())
     where id = tid and queue_pos is null;
  end if;
  return tid;
end;
$$;

create or replace function public.room_library_remove(p_id uuid)
returns void language sql security definer set search_path = public as $$
  delete from public.room_tracks where id = p_id and user_id = auth.uid();
$$;

-- The caller's queue, as a whole, top first: these tracks of theirs in
-- this order, and every other track of theirs back in the library.
create or replace function public.room_queue_set(p_ids uuid[])
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_member() then
    raise exception 'Only league members have a queue.';
  end if;
  if p_ids is null or cardinality(p_ids) > 500 then
    raise exception 'The queue doesn''t add up. Reload the page and try again.';
  end if;
  update public.room_tracks set queue_pos = null
   where user_id = auth.uid() and queue_pos is not null and not (id = any(p_ids));
  update public.room_tracks t set queue_pos = x.ord
    from unnest(p_ids) with ordinality as x(id, ord)
   where t.id = x.id and t.user_id = auth.uid();
end;
$$;

-- ---------------------------------------------------------------- who can call what

revoke all on function public.room_bump() from public, anon, authenticated;
revoke all on function public.room_who(uuid) from public, anon, authenticated;
revoke all on function public.room_touch() from public, anon, authenticated;
revoke all on function public.room_start_next() from public, anon, authenticated;
revoke all on function public.room_advance() from public, anon, authenticated;

revoke all on function public.room_here(bigint) from public, anon;
grant execute on function public.room_here(bigint) to authenticated;
revoke all on function public.room_leave() from public, anon;
grant execute on function public.room_leave() to authenticated;
revoke all on function public.room_step_up() from public, anon;
grant execute on function public.room_step_up() to authenticated;
revoke all on function public.room_step_down() from public, anon;
grant execute on function public.room_step_down() to authenticated;
revoke all on function public.room_skip() from public, anon;
grant execute on function public.room_skip() to authenticated;
revoke all on function public.room_remove_dj(text) from public, anon;
grant execute on function public.room_remove_dj(text) to authenticated;
revoke all on function public.room_vote(int) from public, anon;
grant execute on function public.room_vote(int) to authenticated;
revoke all on function public.room_set_length(bigint, int) from public, anon;
grant execute on function public.room_set_length(bigint, int) to authenticated;
revoke all on function public.room_say(text) from public, anon;
grant execute on function public.room_say(text) to authenticated;
revoke all on function public.room_remove_message(bigint) from public, anon;
grant execute on function public.room_remove_message(bigint) to authenticated;
revoke all on function public.room_recent() from public, anon;
grant execute on function public.room_recent() to authenticated;
revoke all on function public.room_library() from public, anon;
grant execute on function public.room_library() to authenticated;
revoke all on function public.room_library_add(text, text, text, text, int, boolean) from public, anon;
grant execute on function public.room_library_add(text, text, text, text, int, boolean) to authenticated;
revoke all on function public.room_library_remove(uuid) from public, anon;
grant execute on function public.room_library_remove(uuid) to authenticated;
revoke all on function public.room_queue_set(uuid[]) from public, anon;
grant execute on function public.room_queue_set(uuid[]) to authenticated;

-- ---------------------------------------------------------------- the room on Home

-- The same as supabase/migrations/2026-11-26_room_peek.sql.

-- What Home shows of the room: the time on the database's clock, what's
-- playing, the decks in turn order and the crowd, or null when nothing is.
-- Looking doesn't put the caller in the room, and it moves nothing along
-- (room_here does that for the pages in the room), so it leaves out what
-- room_advance would clear: anyone silent for 90 seconds, a track whose
-- time is up, and a room nobody's in.
create or replace function public.room_peek()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  p public.room_plays%rowtype;
begin
  if not public.is_member() then
    raise exception 'Only league members can see the room.';
  end if;
  select pl.* into p
    from public.room_state s join public.room_plays pl on pl.id = s.play_id
   where s.id = 1 and now() < pl.started_at + make_interval(secs => coalesce(pl.seconds, 600));
  if not found or not exists (select 1 from public.room_presence where last_seen > now() - interval '90 seconds') then
    return null;
  end if;
  return jsonb_build_object(
    'now', now(),
    'play', jsonb_build_object(
      'dj', public.room_who(p.user_id), 'platform', p.platform, 'track', p.track,
      'title', p.title, 'artist', p.artist, 'seconds', p.seconds, 'started_at', p.started_at,
      'awesome', (select count(*) from public.room_votes v where v.play_id = p.id and v.vote = 1),
      'lame', (select count(*) from public.room_votes v where v.play_id = p.id and v.vote = -1)),
    'djs', coalesce((select jsonb_agg(public.room_who(d.user_id) order by d.seq)
                       from public.room_djs d join public.room_presence x on x.user_id = d.user_id
                      where x.last_seen > now() - interval '90 seconds'), '[]'::jsonb),
    'crowd', coalesce((select jsonb_agg(public.room_who(x.user_id) order by public.room_who(x.user_id))
                         from public.room_presence x
                        where x.last_seen > now() - interval '90 seconds'), '[]'::jsonb));
end;
$$;

revoke all on function public.room_peek() from public, anon;
grant execute on function public.room_peek() to authenticated;

-- ================================================================ Secret Santa

-- The same as supabase/migrations/2026-11-28_secret_santa.sql (README, Secret
-- Santa): who has whom is sealed by the santa Edge Function, never here in the clear.

-- ---------------------------------------------------------------- tables

-- One draw: a round's Secret Santa. A dry run tells only the admin who drew
-- it, and shows only to them.
create table if not exists public.santa_draws (
  id          text primary key check (id ~ '^[a-z0-9-]{1,40}$'),
  label       text not null check (char_length(btrim(label)) between 1 and 80),
  dry_run     boolean not null default false,
  drawn_by    uuid references auth.users (id) on delete set null,
  drawn_at    timestamptz not null default now(),
  revealed_at timestamptz
);

-- Each giver's giftee, sealed: base64 of AES-GCM's iv and ciphertext, bound
-- to this draw and this giver.
create table if not exists public.santa_pairs (
  draw_id text not null references public.santa_draws (id) on delete cascade,
  giver   uuid not null references auth.users (id) on delete cascade,
  box     text not null check (box ~ '^[A-Za-z0-9+/=]+$' and char_length(box) between 20 and 400),
  primary key (draw_id, giver)
);

-- A note in a member's inbox from the site itself (the first: Secret Santa).
-- Only its member reads it, through my_messages().
create table if not exists public.member_messages (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references auth.users (id) on delete cascade,
  kind       text not null check (kind in ('santa')),
  body       text not null check (char_length(body) between 1 and 500),
  link       text not null default '' check (char_length(link) <= 200),
  created_at timestamptz not null default now()
);
create index if not exists member_messages_user on public.member_messages (user_id, created_at desc);

alter table public.santa_draws     enable row level security;
alter table public.santa_pairs     enable row level security;
alter table public.member_messages enable row level security;
revoke all on table public.santa_draws     from anon, authenticated;
revoke all on table public.santa_pairs     from anon, authenticated;
revoke all on table public.member_messages from anon, authenticated;

-- Secret Santa's push, beside the others that go to one member.
alter table public.site_push_notices drop constraint if exists site_push_notices_kind_check;
alter table public.site_push_notices add constraint site_push_notices_kind_check
  check (kind in ('nudge_submit', 'nudge_vote', 'sitout', 'rotation', 'santa'));

-- ---------------------------------------------------------------- for the Edge Function (secret key only)

-- The members a draw is among, by player id: every one must have a linked
-- account, or the draw can't tell them.
create or replace function public.santa_members(p_players text[])
returns table (competitor_id text, user_id uuid)
language sql stable security definer set search_path = public as $$
  select m.competitor_id, m.user_id from public.members m where m.competitor_id = any (p_players);
$$;

-- Saves a draw the function made: one sealed box per giver. Only the admin
-- draws. Then tells them: everyone in it, or for a dry run only the admin
-- who drew it, in the inbox and by push (never the name: that's only on the
-- site). Answers how many, never who.
create or replace function public.santa_save(p_draw text, p_label text, p_dry boolean, p_by uuid, p_pairs jsonb)
returns int language plpgsql security definer set search_path = public as $$
declare
  n int;
  note text;
begin
  if not exists (select 1 from public.members where user_id = p_by and role = 'admin') then
    raise exception 'Only the admin can draw.';
  end if;
  if exists (select 1 from public.santa_draws where id = p_draw) then
    raise exception 'That draw has been made already.';
  end if;
  if jsonb_typeof(p_pairs) <> 'array' or jsonb_array_length(p_pairs) < 3 then
    raise exception 'A draw needs at least 3 players.';
  end if;
  insert into public.santa_draws (id, label, dry_run, drawn_by) values (p_draw, btrim(p_label), coalesce(p_dry, false), p_by);
  insert into public.santa_pairs (draw_id, giver, box)
  select p_draw, (x->>'giver')::uuid, x->>'box' from jsonb_array_elements(p_pairs) x;
  get diagnostics n = row_count;
  if n <> jsonb_array_length(p_pairs)
     or exists (select 1 from public.santa_pairs s where s.draw_id = p_draw
                 and not exists (select 1 from public.members m where m.user_id = s.giver)) then
    raise exception 'Every giver has to be a member, once.';
  end if;
  note := 'Names have been drawn for ' || btrim(p_label) || '. See who you''re picking a song for on PFML.'
          || ' In visible, pre-voting comments, simply say "A gift for ____." No more context needed.'
          || case when p_dry then ' (A dry run: nobody else was told.)' else '' end;
  insert into public.member_messages (user_id, kind, body, link)
  select s.giver, 'santa', note, './#santa' from public.santa_pairs s
   where s.draw_id = p_draw and (not p_dry or s.giver = p_by);
  perform public.site_notify(s.giver, 'santa', 'PFML', note) from public.santa_pairs s
   where s.draw_id = p_draw and (not p_dry or s.giver = p_by);
  return n;
end;
$$;

-- Who to email about a draw: its givers, or for a dry run only the admin who
-- drew it, at the address they sign in with.
create or replace function public.santa_emails(p_draw text)
returns table (email text)
language sql stable security definer set search_path = public as $$
  select u.email::text from public.santa_draws d
    join public.santa_pairs s on s.draw_id = d.id
    join auth.users u on u.id = s.giver
   where d.id = p_draw and (not d.dry_run or s.giver = d.drawn_by) and u.email is not null;
$$;

-- The admin, emailing again after a draw whose emails didn't all go (Round
-- 13's, 2026-11-30: Resend refused 9 of 19 for coming too fast): the
-- addresses of the picked players who give in that draw, while it isn't
-- revealed, and for a dry run only the admin who drew it. Only the
-- function calls it, after checking the caller is the admin.
create or replace function public.santa_emails_for(p_draw text, p_players text[])
returns table (email text, label text, dry_run boolean)
language sql stable security definer set search_path = public as $$
  select u.email::text, d.label, d.dry_run from public.santa_draws d
    join public.santa_pairs s on s.draw_id = d.id
    join public.members m on m.user_id = s.giver
    join auth.users u on u.id = s.giver
   where d.id = p_draw and d.revealed_at is null and m.competitor_id = any (p_players)
     and (not d.dry_run or s.giver = d.drawn_by) and u.email is not null;
$$;

-- A member's own boxes, from draws they can see: the last 60 days, and a
-- dry run only to whoever drew it.
create or replace function public.santa_box(p_user uuid)
returns table (draw_id text, label text, dry_run boolean, revealed_at timestamptz, box text)
language sql stable security definer set search_path = public as $$
  select d.id, d.label, d.dry_run, d.revealed_at, s.box
    from public.santa_draws d join public.santa_pairs s on s.draw_id = d.id
   where s.giver = p_user and d.drawn_at > now() - interval '60 days'
     and (not d.dry_run or d.drawn_by = p_user)
   order by d.drawn_at desc;
$$;

-- Every box in a draw, for the function: to unseal once the draw is
-- revealed, or to take someone out of it.
create or replace function public.santa_boxes(p_draw text)
returns table (giver uuid, competitor_id text, box text)
language sql stable security definer set search_path = public as $$
  select s.giver, m.competitor_id, s.box
    from public.santa_pairs s join public.members m on m.user_id = s.giver
   where s.draw_id = p_draw;
$$;

-- Someone drops out after the draw: whoever had them takes their giftee,
-- sealed afresh by the function (p_box), and nobody else's changes. That
-- giver is told, as at the draw (never the name), and the function gets
-- what it needs to email them: their address, or none in a dry run that
-- isn't theirs.
create or replace function public.santa_take_out(p_draw text, p_by uuid, p_gone uuid, p_giver uuid, p_box text)
returns table (email text, label text, dry_run boolean)
language plpgsql security definer set search_path = public as $$
declare
  d public.santa_draws%rowtype;
  note text;
  tell boolean;
begin
  if not exists (select 1 from public.members where user_id = p_by and role = 'admin') then
    raise exception 'Only the admin can take someone out of a draw.';
  end if;
  select * into d from public.santa_draws where id = p_draw;
  if not found then raise exception 'That draw is gone.'; end if;
  if d.revealed_at is not null then raise exception 'That draw has been revealed.'; end if;
  if p_gone = p_giver then raise exception 'Nobody was giving to them.'; end if;
  delete from public.santa_pairs where draw_id = p_draw and giver = p_gone;
  if not found then raise exception 'They aren''t in that draw.'; end if;
  update public.santa_pairs set box = p_box where draw_id = p_draw and giver = p_giver;
  if not found then raise exception 'Nobody was giving to them.'; end if;
  tell := not d.dry_run or p_giver = d.drawn_by;
  if tell then
    note := 'There''s been a change to the Secret Santa drawing for ' || d.label || '. See who you''re picking a song for now on PFML.'
            || ' In visible, pre-voting comments, simply say "A gift for ____." No more context needed.';
    insert into public.member_messages (user_id, kind, body, link) values (p_giver, 'santa', note, './#santa');
    perform public.site_notify(p_giver, 'santa', 'PFML', note);
  end if;
  return query select case when tell then (select u.email::text from auth.users u where u.id = p_giver) end, d.label, d.dry_run;
end;
$$;

-- ---------------------------------------------------------------- for pages

-- Whether a member has something to see: their assignment in a draw they
-- can see, or a draw revealed in the last 14 days. Never who: the Edge
-- Function unseals that.
create or replace function public.santa_status()
returns table (draw_id text, label text, dry_run boolean, revealed_at timestamptz, mine boolean)
language sql stable security definer set search_path = public as $$
  select d.id, d.label, d.dry_run, d.revealed_at,
         exists (select 1 from public.santa_pairs s where s.draw_id = d.id and s.giver = auth.uid())
    from public.santa_draws d
   where public.is_member()
     and (not d.dry_run or d.drawn_by = auth.uid())
     and ((d.revealed_at is null and d.drawn_at > now() - interval '60 days'
           and exists (select 1 from public.santa_pairs s where s.draw_id = d.id and s.giver = auth.uid()))
          or d.revealed_at > now() - interval '14 days')
   order by d.drawn_at desc;
$$;

-- The admin's list of draws: how many in each, never who.
create or replace function public.santa_draws_list()
returns table (id text, label text, dry_run boolean, drawn_at timestamptz, revealed_at timestamptz, players int)
language sql stable security definer set search_path = public as $$
  select d.id, d.label, d.dry_run, d.drawn_at, d.revealed_at,
         (select count(*)::int from public.santa_pairs s where s.draw_id = d.id)
    from public.santa_draws d
   where public.is_admin()
   order by d.drawn_at desc;
$$;

-- After voting, the admin reveals a draw: everyone can then see who had
-- whom (a dry run, only its admin).
create or replace function public.santa_reveal(p_draw text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Only the admin can reveal a draw.'; end if;
  update public.santa_draws set revealed_at = now() where id = p_draw and revealed_at is null;
  if not found then raise exception 'That draw is gone, or revealed already.'; end if;
end;
$$;

-- Throws a draw away (a dry run, or one to make again), and the inbox notes
-- it left: found by how santa_save and santa_take_out open them, and by how
-- they opened them before 2026-11-30 ("Your Secret Santa for ...").
create or replace function public.santa_wipe(p_draw text)
returns void language plpgsql security definer set search_path = public as $$
declare
  l text;
begin
  if not public.is_admin() then raise exception 'Only the admin can throw a draw away.'; end if;
  delete from public.santa_draws where id = p_draw returning label into l;
  if not found then raise exception 'That draw is gone.'; end if;
  delete from public.member_messages m
   where m.kind = 'santa'
     and exists (select 1 from unnest(array['Names have been drawn for ' || l || '. ',
                                            'There''s been a change to the Secret Santa drawing for ' || l || '. ',
                                            'Your Secret Santa for ' || l || ' ']) p
                  where left(m.body, char_length(p)) = p);
end;
$$;

-- A member's own notes from the site, newest first.
create or replace function public.my_messages()
returns table (id uuid, kind text, body text, link text, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select x.id, x.kind, x.body, x.link, x.created_at from public.member_messages x
   where x.user_id = auth.uid() and public.is_member()
   order by x.created_at desc limit 20;
$$;

revoke all on function public.santa_members(text[]) from public, anon, authenticated;
grant execute on function public.santa_members(text[]) to service_role;
revoke all on function public.santa_save(text, text, boolean, uuid, jsonb) from public, anon, authenticated;
grant execute on function public.santa_save(text, text, boolean, uuid, jsonb) to service_role;
revoke all on function public.santa_emails(text) from public, anon, authenticated;
grant execute on function public.santa_emails(text) to service_role;
revoke all on function public.santa_emails_for(text, text[]) from public, anon, authenticated;
grant execute on function public.santa_emails_for(text, text[]) to service_role;
revoke all on function public.santa_box(uuid) from public, anon, authenticated;
grant execute on function public.santa_box(uuid) to service_role;
revoke all on function public.santa_boxes(text) from public, anon, authenticated;
grant execute on function public.santa_boxes(text) to service_role;
revoke all on function public.santa_take_out(text, uuid, uuid, uuid, text) from public, anon, authenticated;
grant execute on function public.santa_take_out(text, uuid, uuid, uuid, text) to service_role;
revoke all on function public.santa_status() from public, anon;
grant execute on function public.santa_status() to authenticated;
revoke all on function public.santa_draws_list() from public, anon;
grant execute on function public.santa_draws_list() to authenticated;
revoke all on function public.santa_reveal(text) from public, anon;
grant execute on function public.santa_reveal(text) to authenticated;
revoke all on function public.santa_wipe(text) from public, anon;
grant execute on function public.santa_wipe(text) to authenticated;
revoke all on function public.my_messages() from public, anon;
grant execute on function public.my_messages() to authenticated;

-- ================================================================ Each round's own rules

-- The same as supabase/migrations/2026-11-28_round_rules.sql (README, Each
-- round's own rules): a round starts from its season's settings, and what a
-- commissioner sets differently stays its own when the season's change.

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

-- ---------------------------------------------------------------- storage

insert into storage.buckets (id, name, public)
values ('league-data', 'league-data', false)
on conflict (id) do update set public = false;

insert into storage.buckets (id, name, public)
values ('league-exports', 'league-exports', false)
on conflict (id) do update set public = false;

-- Members can read the site's JSON. Nobody can write through the site;
-- scripts/publish.py writes with the secret key. league-exports has no
-- policy at all, so only the secret key can touch it.
drop policy if exists "members read league data" on storage.objects;
create policy "members read league data" on storage.objects
  for select to authenticated using (bucket_id = 'league-data' and public.is_member());
