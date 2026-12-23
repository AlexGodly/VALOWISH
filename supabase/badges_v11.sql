-- Badges and join date (website v73 / app 13.1). Riot profiles connected to a
-- VALOWISH account show when that VALOWISH account was made, and its badges:
-- Owner for alexgodly, OG for piesda. Nothing is copied: read live, as before.

create or replace function public.vw_badges(uid uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce((select case lower(split_part(u.email, '@', 1))
      when 'alexgodly' then '["owner"]'::jsonb
      when 'piesda' then '["og"]'::jsonb
    end from auth.users u where u.id = uid), '[]'::jsonb);
$$;
revoke all on function public.vw_badges(uuid) from public, anon, authenticated;

create or replace function public.vw_share_build(d_user uuid, d_data jsonb, d_updated timestamptz, only_key text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  d record;
  sec jsonb;
  acc jsonb;
  out_accounts jsonb := '{}'::jsonb;
  k text;
  p jsonb;
  pdata jsonb;
  live jsonb;
  ratings jsonb;
begin
  select d_user as user_id, d_data as data, d_updated as updated_at into d;
  sec := coalesce(d.data->'share'->'sections', '{}'::jsonb);
  -- New in v7: shares made before follow their old switches.
  if not (sec ? 'gear') then sec := sec || jsonb_build_object('gear', coalesce((sec->>'loadouts')::boolean, true)); end if;
  if not (sec ? 'matches') then sec := sec || jsonb_build_object('matches', coalesce((sec->>'combat')::boolean, true)); end if;
  acc := coalesce(d.data->'share'->'accounts', '{}'::jsonb);

  if coalesce((sec->>'ratings')::boolean, false) then
    select coalesce(jsonb_object_agg(r.item_id, r.stars), '{}'::jsonb) into ratings from public.ratings r where r.user_id = d.user_id;
  end if;

  -- The VALOWISH profile ('') and every Riot profile, each with only what's on.
  for k, p in
    select '', jsonb_build_object('riotId', coalesce(d.data->>'name', 'VALOWISH'), 'data', d.data)
    union all
    select e.key, e.value from jsonb_each(coalesce(d.data->'riotProfiles', '{}'::jsonb)) e
  loop
    if only_key is not null and k <> only_key then continue; end if;
    if only_key is null and acc ? k and not coalesce((acc->>k)::boolean, true) then continue; end if;
    pdata := coalesce(p->'data', '{}'::jsonb);
    live := case when k = '' then null else d.data->'riotLive'->k end;
    out_accounts := out_accounts || jsonb_build_object(k, jsonb_strip_nulls(jsonb_build_object(
      'riotId', case when coalesce((sec->>'riotId')::boolean, false) then p->>'riotId' end,
      'region', case when coalesce((sec->>'riotId')::boolean, false) then live->>'region' end,
      'gear', case when coalesce((sec->>'level')::boolean, false) then live->'gear' end,
      'stats', case when coalesce((sec->>'rank')::boolean, false) or coalesce((sec->>'ranked')::boolean, false) or coalesce((sec->>'matches')::boolean, false)
                      or coalesce((sec->>'combat')::boolean, false) or coalesce((sec->>'premier')::boolean, false) then jsonb_strip_nulls(jsonb_build_object(
                 'rank', case when coalesce((sec->>'rank')::boolean, false) then live->'stats'->'rank' end,
                 'acts', case when coalesce((sec->>'ranked')::boolean, false) then live->'stats'->'acts' end,
                 'combat', case when coalesce((sec->>'combat')::boolean, false) then live->'stats'->'combat' end,
                 'premier', case when coalesce((sec->>'premier')::boolean, false) then live->'stats'->'premier' end,
                 'matches', case when coalesce((sec->>'matches')::boolean, false) then live->'stats'->'matches' end,
                 'rrHistory', case when coalesce((sec->>'rank')::boolean, false) then live->'stats'->'rrHistory' end)) end,
      'store', jsonb_strip_nulls(jsonb_build_object(
                 'day', live->'store'->'day', 'dailyEnds', live->'store'->'dailyEnds',
                 'daily', case when coalesce((sec->>'daily')::boolean, false) then live->'store'->'daily' end,
                 'night', case when coalesce((sec->>'night')::boolean, false) then live->'store'->'night' end,
                 'accessories', case when coalesce((sec->>'accessories')::boolean, false) then live->'store'->'accessories' end,
                 'bundles', case when coalesce((sec->>'storeBundles')::boolean, false) then live->'store'->'bundles' end)),
      'calendar', case when coalesce((sec->>'calendar')::boolean, false) then live->'calendar' end,
      'wallet', case when coalesce((sec->>'wallet')::boolean, false) then live->'wallet' end,
      'passes', case when coalesce((sec->>'pass')::boolean, false) then live->'passes' end,
      'missions', case when coalesce((sec->>'missions')::boolean, false) then live->'missions' end,
      'owned', (select jsonb_agg(x) from jsonb_array_elements_text(coalesce(pdata->'owned', '[]'::jsonb)) x where
                 (coalesce((sec->>'skins')::boolean, false) and position(':' in x) = 0)
                 or (coalesce((sec->>'sprays')::boolean, false) and x like 'sprays:%')
                 or (coalesce((sec->>'cards')::boolean, false) and x like 'playercards:%')
                 or (coalesce((sec->>'buddies')::boolean, false) and x like 'buddies:%')
                 or (coalesce((sec->>'flex')::boolean, false) and (x like 'flex:%' or x like 'flexes:%'))
                 or (coalesce((sec->>'titles')::boolean, false) and (x like 'titles:%' or x like 'playertitles:%'))
                 or (coalesce((sec->>'bundles')::boolean, false) and x like 'bundles:%')
                 or (coalesce((sec->>'agents')::boolean, false) and x like 'agents:%')),
      'value', case when coalesce((sec->>'value')::boolean, false) then true end,
      'wishlist', case when coalesce((sec->>'wishlist')::boolean, false) then pdata->'wishlist' end,
      'priority', case when coalesce((sec->>'priority')::boolean, false) then pdata->'priority' end,
      'plans', case when coalesce((sec->>'plan')::boolean, false) then pdata->'buyingPlans' end,
      'favorites', case when coalesce((sec->>'favorites')::boolean, false) then pdata->'favorites' end,
      'loadouts', case when coalesce((sec->>'loadouts')::boolean, false) then pdata->'loadouts' end,
      'gearPresets', case when coalesce((sec->>'loadouts')::boolean, false) then pdata->'gearPresets' end,
      'gearSnapshot', case when coalesce((sec->>'gear')::boolean, false) then pdata->'gearSnapshot' end,
      'tierLists', case when coalesce((sec->>'tierlists')::boolean, false) then pdata->'tierLists' end,
      'customLists', case when coalesce((sec->>'lists')::boolean, false) then pdata->'customLists' end,
      'purchases', case when coalesce((sec->>'purchases')::boolean, false) then pdata->'purchases' end
    )));
  end loop;

  return jsonb_build_object(
    'v', 8,
    -- v8 (website v73 / app 13.1): when the VALOWISH account was made, and its badges.
    'joined', (select u.created_at from auth.users u where u.id = d.user_id),
    'badges', public.vw_badges(d.user_id),
    'name', case when only_key is null and coalesce((sec->>'riotId')::boolean, false) then d.data->>'name' end,
    'updated_at', d.updated_at,
    'ratings', ratings,
    'order', case when only_key is null then coalesce(d.data->'share'->'order', '[]'::jsonb) else jsonb_build_array(only_key) end,
    'username', case when only_key is null and coalesce((d.data->'share'->>'byName')::boolean, false) then (select split_part(u.email, '@', 1) from auth.users u where u.id = d.user_id) end,
    'accounts', out_accounts);
end;
$$;
revoke all on function public.vw_share_build(uuid, jsonb, timestamptz, text) from public, anon, authenticated;

-- Social cards get them too.
create or replace function public.vw_user_card(uid uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_strip_nulls(jsonb_build_object(
    'username', split_part(u.email, '@', 1),
    'name', case when coalesce((v.data->'share'->'sections'->>'riotId')::boolean, true) then v.data->>'name' end,
    'pfp', coalesce(nullif(v.data->>'pfp', ''),
      (select l.value->'gear'->>'card' from jsonb_each(coalesce(v.data->'riotLive', '{}'::jsonb)) l limit 1)),
    'page', coalesce((v.data->'share'->>'on')::boolean, false),
    'joined', u.created_at,
    'badges', public.vw_badges(u.id)
  ))
  from auth.users u left join public.valowish_data v on v.user_id = u.id
  where u.id = uid;
$$;
revoke all on function public.vw_user_card(uuid) from public;
