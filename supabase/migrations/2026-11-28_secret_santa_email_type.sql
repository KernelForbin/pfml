-- Secret Santa, a fix (2026-11-28; README, Secret Santa): Supabase's
-- auth.users.email is varchar(255), and these two returned it where text
-- was promised, which the rehearsal's take-out check caught on the live
-- database. Run once in the SQL Editor, after
-- 2026-11-28_secret_santa.sql. Their grants stay as they were.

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
    note := 'Your Secret Santa for ' || d.label || ' has changed. See who you''re picking a song for now on PFML.'
            || ' When you submit, leave a comment that''s hidden until after voting: who you had, and why you chose the track for them. Your gift note.';
    insert into public.member_messages (user_id, kind, body, link) values (p_giver, 'santa', note, './#santa');
    perform public.site_notify(p_giver, 'santa', 'PFML', note);
  end if;
  return query select case when tell then (select u.email::text from auth.users u where u.id = p_giver) end, d.label, d.dry_run;
end;
$$;
