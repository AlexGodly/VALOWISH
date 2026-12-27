-- VALOWISH 27.6: collector stats: the day streak and the counts (VALORANT
-- games, sold, bought, trades, gifts, gambling plays). Nothing is copied.
create or replace function public.vw_collector(uname text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select public.vw_collector_card(u.id) || jsonb_strip_nulls(jsonb_build_object(
    'joined', u.created_at,
    'earned', coalesce((public.vw_mg(v.data)->>'earned')::int, 0),
    'packs', coalesce((public.vw_cb(v.data)->>'packs')::int, 0),
    'checkIn', public.vw_cb(v.data)->'checkIn',
    'games', public.vw_mg(v.data)->'games',
    'streak', public.vw_mg(v.data)->'streak',
    'counts', public.vw_mg(v.data)->'counts',
    'bg', nullif(left(coalesce(v.data->>'collectorBg', ''), 80), ''),
    'cpfp', nullif(left(lower(coalesce(v.data->>'collectorPfp', '')), 120), ''),
    'cards', case when jsonb_typeof(public.vw_cb(v.data)->'cards') = 'object' then public.vw_cb(v.data)->'cards' else '{}'::jsonb end,
    'recent', public.vw_cb(v.data)->'recent'))
  from auth.users u join public.valowish_data v on v.user_id = u.id
  where uname is not null and u.email = lower(trim(uname)) || '@users.valowish.app'
    and not coalesce((public.vw_cb(v.data)->>'private')::boolean, false);
$$;
revoke all on function public.vw_collector(text) from public;
grant execute on function public.vw_collector(text) to anon, authenticated;
