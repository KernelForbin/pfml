-- Made-up people for the rehearsals on a throwaway Postgres
-- (scripts/sql_checks.py): six accounts, eight players, the first account
-- the admin. Nobody here is real, and none of it is league data.

insert into auth.users (id, email) select gen_random_uuid(), 'u' || g || '@example.test' from generate_series(1, 6) g;
insert into public.players (competitor_id, name) select 'c' || g, 'Player ' || g from generate_series(1, 8) g;
insert into public.members (user_id, competitor_id, role, created_at)
select u.id, 'c' || row_number() over (order by u.email), case when u.email = 'u1@example.test' then 'admin' else 'member' end,
       now() + (row_number() over (order by u.email)) * interval '1 minute'
  from auth.users u;
