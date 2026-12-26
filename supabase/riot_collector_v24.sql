-- VALOWISH 18.0.2: a Riot account's page links to its owner's collector
-- profile (only when their collection isn't hidden).
create or replace function public.vw_riot_badges(riot_puuid text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_strip_nulls(jsonb_build_object('joined', u.created_at, 'badges', public.vw_badges(u.id),
    'collector', case when coalesce((public.vw_cb(v.data)->>'private')::boolean, false) then null else split_part(u.email, '@', 1) end))
  from public.valowish_data v join auth.users u on u.id = v.user_id
  where riot_puuid is not null and char_length(riot_puuid) = 36 and v.data->'riotProfiles' ? riot_puuid
  order by u.created_at limit 1;
$$;
revoke all on function public.vw_riot_badges(text) from public;
grant execute on function public.vw_riot_badges(text) to anon, authenticated;
