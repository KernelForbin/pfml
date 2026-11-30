-- Secret Santa (asked 2026-11-28; README, Secret Santa): each player is
-- secretly given another, in one loop through everyone, to pick a song for.
-- Run once in the Supabase SQL Editor. The same as the block in schema.sql.
--
-- Who has whom is never readable here in the clear. The `santa` Edge
-- Function draws, and stores each giftee encrypted with a key that exists
-- only as its own secret (SANTA_KEY); this database keeps the scrambled
-- box. Nobody signed in reads these tables, the admin included: only the
-- functions below, and the ones that hand out a box take the secret key.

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
