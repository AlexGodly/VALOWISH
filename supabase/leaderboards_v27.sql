-- VALOWISH 27.8: leaderboards: top 50, anyone's rank on any board, and a
-- collector's ranks on every board. Read live; nothing is copied.
create or replace function public.vw_top_stat(stat text)
returns table (username text, best integer, pfp text, badges jsonb) language sql stable security definer set search_path = '' as $$
  select split_part(u.email, '@', 1),
         case when stat = 'level' then floor(sqrt(public.vw_xp(v.data) / 4000))::int + 1
              else coalesce((public.vw_mg(v.data)->>'coins')::int, 0) end as best,
         public.vw_pfp(v.data), public.vw_badges(u.id)
  from public.valowish_data v join auth.users u on u.id = v.user_id
  where stat in ('wishcoins', 'level')
    and u.email like '%@users.valowish.app'
    and public.vw_xp(v.data) > 0
    and not coalesce((public.vw_cb(v.data)->>'private')::boolean, false)
  order by 2 desc, public.vw_xp(v.data) desc
  limit 50;
$$;
revoke all on function public.vw_top_stat(text) from public;
grant execute on function public.vw_top_stat(text) to anon, authenticated;

create or replace function public.vw_top_scores(game text)
returns table (username text, best integer, pfp text, badges jsonb) language sql stable security definer set search_path = '' as $$
  select split_part(u.email, '@', 1), g.best, public.vw_pfp(v.data), public.vw_badges(u.id)
  from public.vw_game_scores g join auth.users u on u.id = g.user_id
  left join public.valowish_data v on v.user_id = g.user_id
  where g.game = vw_top_scores.game
  order by g.best desc, g.updated_at asc
  limit 50;
$$;
revoke all on function public.vw_top_scores(text) from public;
grant execute on function public.vw_top_scores(text) to anon, authenticated;

-- Everyone on one board, ranked (used by the two functions below).
create or replace function public.vw_board_all(board text)
returns table (username text, best integer, rnk bigint, total bigint) language sql stable security definer set search_path = '' as $$
  with s as (
    select split_part(u.email, '@', 1) as username,
           case when board = 'level' then floor(sqrt(public.vw_xp(v.data) / 4000))::int + 1
                else coalesce((public.vw_mg(v.data)->>'coins')::int, 0) end as best,
           public.vw_xp(v.data) as tie
    from public.valowish_data v join auth.users u on u.id = v.user_id
    where board in ('wishcoins', 'level')
      and u.email like '%@users.valowish.app'
      and public.vw_xp(v.data) > 0
      and not coalesce((public.vw_cb(v.data)->>'private')::boolean, false)
    union all
    select split_part(u.email, '@', 1), g.best, -extract(epoch from g.updated_at)
    from public.vw_game_scores g join auth.users u on u.id = g.user_id
    where board not in ('wishcoins', 'level') and g.game = board
  )
  select username, best, row_number() over (order by best desc, tie desc), count(*) over () from s;
$$;
revoke all on function public.vw_board_all(text) from public, anon, authenticated;

-- Find people on a board by username: their rank and score (up to 20).
create or replace function public.vw_board_find(board text, q text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('username', a.username, 'best', a.best, 'rank', a.rnk, 'total', a.total,
                                               'pfp', public.vw_pfp(v.data), 'badges', public.vw_badges(u.id)) order by a.rnk), '[]'::jsonb)
  from (select * from public.vw_board_all(board) where coalesce(q, '') <> '' and username ilike '%' || q || '%' order by rnk limit 20) a
  join auth.users u on lower(u.email) = a.username || '@users.valowish.app'
  left join public.valowish_data v on v.user_id = u.id;
$$;
revoke all on function public.vw_board_find(text, text) from public;
grant execute on function public.vw_board_find(text, text) to anon, authenticated;

-- A collector's rank on every board they're on.
create or replace function public.vw_collector_ranks(uname text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('board', b.board, 'rank', r.rnk, 'best', r.best, 'total', r.total) order by r.rnk), '[]'::jsonb)
  from (
    select 'wishcoins' as board union all select 'level'
    union all select distinct g.game from public.vw_game_scores g join auth.users u on u.id = g.user_id
      where lower(u.email) = lower(trim(uname)) || '@users.valowish.app'
  ) b
  cross join lateral (select * from public.vw_board_all(b.board) a where a.username = lower(trim(uname))) r;
$$;
revoke all on function public.vw_collector_ranks(text) from public;
grant execute on function public.vw_collector_ranks(text) to anon, authenticated;
