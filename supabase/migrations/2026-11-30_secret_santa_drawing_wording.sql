-- Secret Santa, the drawing's wording (2026-11-30; README, Secret Santa):
-- the inbox note and the push open "Names have been drawn for Round 13."
-- (and "There's been a change to the Secret Santa drawing for ..." when
-- someone's taken out), not "Your Secret Santa for ...", since the reader is
-- the one giving. santa_wipe finds a draw's notes by those openings, so it
-- changes too. Run once in the SQL Editor, after
-- 2026-11-30_secret_santa_gift_comment.sql. Their grants stay as they were.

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
