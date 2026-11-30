-- Secret Santa, emailing again (2026-11-30; README, Secret Santa): Round
-- 13's draw emailed its 19 players one request at a time, Resend refused 9
-- for going past its 10 requests a second (429), and the santa function now
-- sends a draw's emails in one batch. This adds what its new "email" action
-- reads: the addresses of the players the admin picks, in a draw not yet
-- revealed. Run once in the SQL Editor, after
-- 2026-11-30_secret_santa_drawing_wording.sql; then deploy the santa
-- function.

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

revoke all on function public.santa_emails_for(text, text[]) from public, anon, authenticated;
grant execute on function public.santa_emails_for(text, text[]) to service_role;
