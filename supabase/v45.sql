-- VALOWISH 45.0: the Stats tab of a profile.
-- The order of its numbers and the hidden ones go with the layout, and a hidden
-- number doesn't leave the server. Changes two functions, no data.
create or replace function public.vw_layout(d jsonb)
 returns jsonb
 language sql
 stable security definer
 set search_path to ''
as $function$
  select jsonb_strip_nulls(jsonb_build_object(
    'tabs', s->'tabs', 'home', s->'home', 'blocks', s->'blocks', 'fold', s->'fold',
    'stats', s->'stats', 'statsOff', s->'statsOff',
    'blocksOff', case when jsonb_typeof(s->'blocksOff') = 'array' then s->'blocksOff' else '[]'::jsonb end,
    'tabsOff', (case when jsonb_typeof(s->'tabsOff') = 'array' then (s->'tabsOff') - 'cards' else '[]'::jsonb end)
      || case when coalesce((public.vw_cb(d)->>'private')::boolean, false) then '["cards"]'::jsonb else '[]'::jsonb end))
  from (select case when jsonb_typeof(d->'share') = 'object' then d->'share' else '{}'::jsonb end as s) x;
$function$;

create or replace function public.vw_cards_of(u_id uuid, d jsonb, joined timestamp with time zone, own boolean)
 returns jsonb
 language sql
 stable security definer
 set search_path to ''
as $function$
  select case
    when not (d ? 'minigames' or d ? 'cardBook') then null
    when not own and (coalesce((public.vw_cb(d)->>'private')::boolean, false)
      or (coalesce((d->'share'->>'all')::boolean, false) and not coalesce((d->'share'->>'on')::boolean, true))) then null
    else (public.vw_collector_card(u_id) || jsonb_strip_nulls(jsonb_build_object(
      'name', public.vw_name(d),
      'joined', joined,
      'earned', coalesce((public.vw_mg(d)->>'earned')::bigint, 0),
      'packs', coalesce((public.vw_cb(d)->>'packs')::int, 0),
      'checkIn', public.vw_cb(d)->'checkIn',
      'playStreak', public.vw_cb(d)->'playStreak',
      'games', case when own or not s.off @> '["plays"]' then public.vw_mg(d)->'games' end,
      'streak', case when own or not s.off @> '["streak"]' then public.vw_mg(d)->'streak' end,
      'counts', case when own or jsonb_typeof(public.vw_mg(d)->'counts') is distinct from 'object' then public.vw_mg(d)->'counts'
        else (public.vw_mg(d)->'counts') - array(select jsonb_array_elements_text(s.off)) end,
      'statsOff', case when not own and s.off <> '[]'::jsonb then s.off end,
      'bg', public.vw_bg(d),
      'cpfp', public.vw_pfp(d),
      'cards', case when jsonb_typeof(public.vw_cb(d)->'cards') = 'object' then public.vw_cb(d)->'cards' else '{}'::jsonb end,
      'recent', public.vw_cb(d)->'recent')))
      - case when own or public.vw_on(s.sec, 'colCards', true) then '{}'::text[] else array['cards', 'recent', 'unique'] end
      - case when own or public.vw_on(s.sec, 'colCoins', true) then '{}'::text[] else array['coins', 'earned'] end
      - case when own or public.vw_on(s.sec, 'colStats', true) then '{}'::text[] else array['games', 'counts', 'streak', 'playStreak', 'checkIn', 'packs'] end
      || case when own or public.vw_on(s.sec, 'colMarket', true) then '{}'::jsonb else '{"noMarket": true}'::jsonb end
    end
  from (select case when jsonb_typeof(d->'share'->'sections') = 'object' then d->'share'->'sections' else '{}'::jsonb end as sec,
    case when jsonb_typeof(d->'share'->'statsOff') = 'array' then d->'share'->'statsOff' else '[]'::jsonb end as off) s;
$function$;
