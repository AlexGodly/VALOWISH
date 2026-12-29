-- VALOWISH 42.0, second part: leaderboards by VALORANT rank and by what the
-- skins are worth, and agent mastery on profiles. Nothing is copied.

-- Someone's number on one of the two boards; null when they hide it.
create or replace function public.vw_val_score(d jsonb, board text)
returns integer language sql immutable set search_path = '' as $$
  select case
    when coalesce(d->'share'->>'on', '') = 'false' then null
    when board = 'rank' and coalesce(d->'share'->'sections'->>'rank', '') <> 'false' then (
      select max((r->>'tier')::numeric::int * 10000 + least(9999, greatest(0, coalesce((r->>'rr')::numeric::int, 0))))
      from jsonb_each(case when jsonb_typeof(d->'riotLive') = 'object' then d->'riotLive' else '{}'::jsonb end) e
      cross join lateral (select e.value->'stats'->'rank' as r) x
      where jsonb_typeof(r->'tier') = 'number' and (r->>'tier')::numeric between 3 and 30
        and coalesce(d->'share'->'accounts'->>e.key, '') <> 'false'
        and coalesce(d->'share'->'accSections'->e.key->>'rank', '') <> 'false')
    when board = 'worth' and coalesce(d->'share'->'sections'->>'value', '') <> 'false' and jsonb_typeof(d->'worth') = 'number' then
      least(20000000, (d->>'worth')::numeric)::int
  end;
$$;
revoke all on function public.vw_val_score(jsonb, text) from public, anon, authenticated;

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
    select x.username, x.best, 0 from (
      select split_part(u.email, '@', 1) as username, public.vw_val_score(v.data, board) as best
      from public.valowish_data v join auth.users u on u.id = v.user_id
      where board in ('rank', 'worth') and u.email like '%@users.valowish.app'
    ) x where x.best > 0
    union all
    select split_part(u.email, '@', 1), g.best, -extract(epoch from g.updated_at)
    from public.vw_game_scores g join auth.users u on u.id = g.user_id
    where board not in ('wishcoins', 'level', 'rank', 'worth') and g.game = board
  )
  select username, best, row_number() over (order by best desc, tie desc, username), count(*) over () from s;
$$;
revoke all on function public.vw_board_all(text) from public, anon, authenticated;

create or replace function public.vw_top_stat(stat text)
returns table (username text, best integer, pfp text, badges jsonb) language sql stable security definer set search_path = '' as $$
  select x.username, x.best, x.pfp, x.badges from (
    select split_part(u.email, '@', 1) as username,
           case when stat = 'level' then floor(sqrt(public.vw_xp(v.data) / 4000))::int + 1
                when stat = 'wishcoins' then coalesce((public.vw_mg(v.data)->>'coins')::int, 0)
                else public.vw_val_score(v.data, stat) end as best,
           public.vw_xp(v.data) as tie, public.vw_pfp(v.data) as pfp, public.vw_badges(u.id) as badges
    from public.valowish_data v join auth.users u on u.id = v.user_id
    where stat in ('wishcoins', 'level', 'rank', 'worth')
      and u.email like '%@users.valowish.app'
      and (stat in ('rank', 'worth') or (public.vw_xp(v.data) > 0 and not coalesce((public.vw_cb(v.data)->>'private')::boolean, false)))
      and u.id <> all ((select public.vw_hidden_ids())::uuid[])
  ) x
  where stat in ('wishcoins', 'level') or x.best > 0
  order by x.best desc, case when stat in ('rank', 'worth') then 0 else x.tie end desc, x.username
  limit 50;
$$;
revoke all on function public.vw_top_stat(text) from public;
grant execute on function public.vw_top_stat(text) to anon, authenticated;

create or replace function public.vw_collector_ranks(uname text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('board', b.board, 'rank', r.rnk, 'best', r.best, 'total', r.total) order by r.rnk), '[]'::jsonb)
  from (select unnest(array['wishcoins', 'level', 'rank', 'worth']) as board) b
  cross join lateral (select * from public.vw_board_all(b.board) a where a.username = lower(trim(uname))) r;
$$;
revoke all on function public.vw_collector_ranks(text) from public;
grant execute on function public.vw_collector_ranks(text) to anon, authenticated;

do $do$
declare src text;
begin
  src := pg_get_functiondef('public.vw_share_build2(uuid, jsonb, timestamptz, text, boolean)'::regprocedure);
  if src !~ '''mastery''' then
    src := replace(src, E'      ''checkpoints'', case when', E'      ''mastery'', case when public.vw_on(sec, ''mastery'', allm) then live->''mastery'' end,\n      ''checkpoints'', case when');
    execute src;
  end if;
end;
$do$;

-- Someone's friends, for the Friends tab of their profile: the same rules as the
-- profile itself, and nobody who is hidden, blocked or private is named.
create or replace function public.vw_friends_of(uname text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
  who uuid;
  d jsonb;
  hid uuid[] := public.vw_hidden_ids();
begin
  if uname is null or char_length(uname) not between 3 and 40 then return '{"hidden": true}'::jsonb; end if;
  select u.id, coalesce(v.data, '{}'::jsonb) into who, d from auth.users u left join public.valowish_data v on v.user_id = u.id
    where u.email = lower(trim(uname)) || '@users.valowish.app' limit 1;
  if who is null then return '{"hidden": true}'::jsonb; end if;
  if me is distinct from who and (who = any (hid) or not public.vw_share_on(d) or not public.vw_share_named(d) or (public.vw_layout(d)->'tabsOff') ? 'friends') then
    return '{"hidden": true}'::jsonb;
  end if;
  return jsonb_build_object('friends', coalesce((
    select jsonb_agg(public.vw_user_card(f.id) order by f.at desc) from (
      select case when r.from_id = who then r.to_id else r.from_id end as id, r.created_at as at
      from public.vw_friend_requests r where r.accepted and (r.from_id = who or r.to_id = who)
      order by r.created_at desc limit 300) f
    left join public.valowish_data v on v.user_id = f.id
    where f.id <> all (hid) and (me = who or f.id = me or (public.vw_share_on(coalesce(v.data, '{}'::jsonb)) and public.vw_share_named(coalesce(v.data, '{}'::jsonb))))), '[]'::jsonb));
end;
$$;
revoke all on function public.vw_friends_of(text) from public;
grant execute on function public.vw_friends_of(text) to anon, authenticated;

select 'ok' as v42b,
  (select prosrc like '%mastery%' from pg_proc where proname = 'vw_share_build2') as profiles,
  (select count(*) from public.vw_top_stat('level')) as level_board,
  (select count(*) from public.vw_top_stat('rank')) as rank_board,
  (select count(*) from public.vw_top_stat('worth')) as worth_board,
  (select count(distinct data->'cardBook'->>'seed') || ' of ' || count(data->'cardBook'->>'seed') from public.valowish_data) as own_shops;
