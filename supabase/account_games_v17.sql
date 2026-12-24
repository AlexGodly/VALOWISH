-- Minigames on the VALOWISH account (website v83 / app 14.1.5). Older app
-- versions saved Minigames and cards inside the open Riot profile; until those
-- players update, the profile with the most XP is read instead.
create or replace function public.vw_mg(d jsonb)
returns jsonb language sql immutable set search_path = '' as $$
  select case when d->'minigames' ? 'xp' then d->'minigames'
    else coalesce((select p.value->'data'->'minigames' from jsonb_each(case when jsonb_typeof(d->'riotProfiles') = 'object' then d->'riotProfiles' else '{}'::jsonb end) p
                   where p.value->'data'->'minigames' ? 'xp'
                   order by (p.value->'data'->'minigames'->>'xp')::numeric * case when coalesce((p.value->'data'->'minigames'->>'xp100')::boolean, false) then 1 else 100 end desc
                   limit 1), '{}'::jsonb) end;
$$;
revoke all on function public.vw_mg(jsonb) from public, anon, authenticated;

create or replace function public.vw_cb(d jsonb)
returns jsonb language sql immutable set search_path = '' as $$
  select case when jsonb_typeof(d->'cardBook'->'cards') = 'object' and d->'cardBook'->'cards' <> '{}'::jsonb then d->'cardBook'
    else coalesce((select p.value->'data'->'cardBook' from jsonb_each(case when jsonb_typeof(d->'riotProfiles') = 'object' then d->'riotProfiles' else '{}'::jsonb end) p
                   where jsonb_typeof(p.value->'data'->'cardBook'->'cards') = 'object'
                   order by (select count(*) from jsonb_object_keys(p.value->'data'->'cardBook'->'cards')) desc
                   limit 1), coalesce(d->'cardBook', '{}'::jsonb)) end;
$$;
revoke all on function public.vw_cb(jsonb) from public, anon, authenticated;

create or replace function public.vw_xp(d jsonb)
returns numeric language sql immutable set search_path = '' as $$
  select coalesce((public.vw_mg(d)->>'xp')::numeric, 0) * case when coalesce((public.vw_mg(d)->>'xp100')::boolean, false) then 1 else 100 end;
$$;
revoke all on function public.vw_xp(jsonb) from public, anon, authenticated;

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
  limit 20;
$$;
revoke all on function public.vw_top_stat(text) from public;
grant execute on function public.vw_top_stat(text) to anon, authenticated;

create or replace function public.vw_collector_card(u_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_strip_nulls(jsonb_build_object(
    'username', split_part(u.email, '@', 1),
    'pfp', public.vw_pfp(v.data),
    'badges', public.vw_badges(u.id),
    'xp', public.vw_xp(v.data)::bigint,
    'coins', coalesce((public.vw_mg(v.data)->>'coins')::int, 0),
    'unique', (select count(*) from jsonb_each(case when jsonb_typeof(public.vw_cb(v.data)->'cards') = 'object' then public.vw_cb(v.data)->'cards' else '{}'::jsonb end) c where (c.value)::text ~ '^[0-9]+$' and (c.value)::int > 0)))
  from auth.users u join public.valowish_data v on v.user_id = u.id
  where u.id = u_id;
$$;
revoke all on function public.vw_collector_card(uuid) from public, anon, authenticated;

create or replace function public.vw_collector_search(q text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(public.vw_collector_card(u.id) order by split_part(u.email, '@', 1)), '[]'::jsonb)
  from (select u.id, u.email from public.valowish_data v join auth.users u on u.id = v.user_id
        where q is not null and char_length(trim(q)) >= 2 and char_length(q) <= 40
          and u.email like '%@users.valowish.app'
          and split_part(u.email, '@', 1) like '%' || replace(replace(lower(trim(q)), '%', ''), '_', '\_') || '%'
          and (public.vw_mg(v.data) <> '{}'::jsonb or public.vw_cb(v.data) <> '{}'::jsonb)
          and not coalesce((public.vw_cb(v.data)->>'private')::boolean, false)
        limit 20) u;
$$;
revoke all on function public.vw_collector_search(text) from public;
grant execute on function public.vw_collector_search(text) to anon, authenticated;

create or replace function public.vw_collector(uname text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select public.vw_collector_card(u.id) || jsonb_strip_nulls(jsonb_build_object(
    'joined', u.created_at,
    'earned', coalesce((public.vw_mg(v.data)->>'earned')::int, 0),
    'packs', coalesce((public.vw_cb(v.data)->>'packs')::int, 0),
    'checkIn', public.vw_cb(v.data)->'checkIn',
    'games', public.vw_mg(v.data)->'games',
    'cards', case when jsonb_typeof(public.vw_cb(v.data)->'cards') = 'object' then public.vw_cb(v.data)->'cards' else '{}'::jsonb end,
    'recent', public.vw_cb(v.data)->'recent'))
  from auth.users u join public.valowish_data v on v.user_id = u.id
  where uname is not null and u.email = lower(trim(uname)) || '@users.valowish.app'
    and not coalesce((public.vw_cb(v.data)->>'private')::boolean, false);
$$;
revoke all on function public.vw_collector(text) from public;
grant execute on function public.vw_collector(text) to anon, authenticated;

select * from public.vw_top_stat('level');
