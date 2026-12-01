-- Secret Santa, throwing a draw away (2026-11-30; README, Secret Santa):
-- santa_wipe found a draw's inbox notes by how they open, which is by the
-- draw's label, and two draws can share a label. Throwing away a dry run
-- labelled like the real draw would have taken the real draw's note out of
-- every giver's inbox too. Each note now carries its draw, and goes with
-- that draw and no other. Run once in the SQL Editor, after
-- 2026-11-30_secret_santa_drawing_wording.sql. It ends by showing three
-- counts, never a name. The functions' grants stay as they were.

-- A Secret Santa note's draw: thrown away, the draw takes its own notes
-- and nobody else's.
alter table public.member_messages add column if not exists draw_id text
  references public.santa_draws (id) on delete cascade;

-- The notes already there. A draw's own note was written in the same
-- transaction as the draw, so they share a timestamp to the microsecond:
-- that finds its draw even where two draws share a label.
update public.member_messages m set draw_id = d.id
  from public.santa_draws d
 where m.kind = 'santa' and m.draw_id is null and m.created_at = d.drawn_at
   and (left(m.body, char_length('Names have been drawn for ' || d.label || '. ')) = 'Names have been drawn for ' || d.label || '. '
        or left(m.body, char_length('Your Secret Santa for ' || d.label || ' ')) = 'Your Secret Santa for ' || d.label || ' ');

-- The rest (a take-out's note, written later): by how it opens, and only
-- where exactly one draw it could belong to is left. Where two could be
-- its draw, it's left alone, and no draw thrown away will take it.
update public.member_messages m set draw_id = one.draw_id
  from (select x.id, min(d.id) as draw_id
          from public.member_messages x
          join public.santa_draws d
            on x.created_at >= d.drawn_at
           and exists (select 1 from unnest(array['Names have been drawn for ' || d.label || '. ',
                                                  'There''s been a change to the Secret Santa drawing for ' || d.label || '. ',
                                                  'Your Secret Santa for ' || d.label || ' ']) p
                        where left(x.body, char_length(p)) = p)
         where x.kind = 'santa' and x.draw_id is null
         group by x.id
        having count(*) = 1) one
 where m.id = one.id;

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
  insert into public.member_messages (user_id, kind, body, link, draw_id)
  select s.giver, 'santa', note, './#santa', p_draw from public.santa_pairs s
   where s.draw_id = p_draw and (not p_dry or s.giver = p_by);
  perform public.site_notify(s.giver, 'santa', 'PFML', note) from public.santa_pairs s
   where s.draw_id = p_draw and (not p_dry or s.giver = p_by);
  return n;
end;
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
    insert into public.member_messages (user_id, kind, body, link, draw_id) values (p_giver, 'santa', note, './#santa', p_draw);
    perform public.site_notify(p_giver, 'santa', 'PFML', note);
  end if;
  return query select case when tell then (select u.email::text from auth.users u where u.id = p_giver) end, d.label, d.dry_run;
end;
$$;

-- Throws a draw away (a dry run, or one to make again). Its pairs and the
-- inbox notes it left go with it, each tied to it by the draw's id (on
-- delete cascade): never found by the label, which two draws can share.
create or replace function public.santa_wipe(p_draw text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Only the admin can throw a draw away.'; end if;
  delete from public.santa_draws where id = p_draw;
  if not found then raise exception 'That draw is gone.'; end if;
end;
$$;

-- What it found, in counts: every note should have its draw. One left
-- alone stays in its inbox whatever is thrown away.
select (select count(*) from public.santa_draws) as draws,
       count(*) filter (where draw_id is not null) as notes_with_their_draw,
       count(*) filter (where draw_id is null) as notes_left_alone
  from public.member_messages where kind = 'santa';
