-- VALOWISH 37.0: who in a match is on VALOWISH, asked once for everyone in it.
-- Nothing is stored. Only people who have seen the 36.0 notice, whose profile
-- is public and who let their Riot accounts open it (and always yourself).

create or replace function public.vw_riot_people(ids text[])
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_object_agg(x.id, jsonb_strip_nulls(jsonb_build_object('l', x.link, 'n', x.name, 'p', x.pfp, 'b', x.badge))), '{}'::jsonb)
  from (
    select distinct on (q.id) q.id,
      case when v.user_id = auth.uid() or coalesce((v.data->'share'->>'byName')::boolean, false) then split_part(u.email, '@', 1) else v.data->'share'->>'id' end as link,
      coalesce(public.vw_name(v.data), case when v.user_id = auth.uid() or coalesce((v.data->'share'->>'byName')::boolean, false) then split_part(u.email, '@', 1) end) as name,
      public.vw_pfp(v.data) as pfp,
      to_jsonb(public.vw_badges(v.user_id))->0 as badge
    from (select distinct i as id from unnest(ids[1:60]) i where char_length(i) = 36) q
    join public.valowish_data v on v.data->'riotProfiles' ? q.id
    join auth.users u on u.id = v.user_id
    where v.user_id = auth.uid() or (
      coalesce((v.data->'share'->>'all')::boolean, false)
      and coalesce((v.data->'share'->>'on')::boolean, false)
      and coalesce((v.data->'share'->>'findable')::boolean, true)
      and coalesce((v.data->'share'->'accounts'->>q.id)::boolean, true)
      and coalesce(v.data->'share'->'perRiot'->q.id->>'show', 'profile') = 'profile')
    order by q.id, u.created_at) x
  where x.link is not null;
$$;
revoke all on function public.vw_riot_people(text[]) from public;
grant execute on function public.vw_riot_people(text[]) to anon, authenticated;

create or replace function public.vw_share_build2(d_user uuid, d_data jsonb, d_updated timestamptz, only_key text, own boolean)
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
  allm boolean := coalesce((d_data->'share'->>'all')::boolean, false);
  base jsonb;
begin
  select d_user as user_id, d_data as data, d_updated as updated_at into d;
  sec := case when own then '{}'::jsonb else coalesce(d.data->'share'->'sections', '{}'::jsonb) end;
  allm := allm or own;
  -- New in v7: shares made before follow their old switches.
  if not allm and not (sec ? 'gear') then sec := sec || jsonb_build_object('gear', coalesce((sec->>'loadouts')::boolean, true)); end if;
  if not allm and not (sec ? 'matches') then sec := sec || jsonb_build_object('matches', coalesce((sec->>'combat')::boolean, true)); end if;
  acc := case when own then '{}'::jsonb else coalesce(d.data->'share'->'accounts', '{}'::jsonb) end;
  base := sec;

  if public.vw_on(sec, 'ratings', allm) then
    select coalesce(jsonb_object_agg(r.item_id, r.stars), '{}'::jsonb) into ratings from public.ratings r where r.user_id = d.user_id;
  end if;

  -- The VALOWISH profile ('') and every Riot profile, each with only what's on.
  for k, p in
    select '', jsonb_build_object('riotId', coalesce(public.vw_name(d.data), 'VALOWISH'), 'data', d.data)
    union all
    select e.key, e.value from jsonb_each(coalesce(d.data->'riotProfiles', '{}'::jsonb)) e
  loop
    if only_key is not null and k <> only_key then continue; end if;
    if only_key is null and acc ? k and not coalesce((acc->>k)::boolean, true) then continue; end if;
    -- 36.0: with a Riot account there are no separate VALOWISH lists.
    if k = '' and allm and jsonb_typeof(d.data->'riotProfiles') = 'object' and d.data->'riotProfiles' <> '{}'::jsonb then continue; end if;
    -- 36.0: a section can also be hidden for one account only.
    sec := base || case when own then '{}'::jsonb else coalesce(d.data->'share'->'accSections'->k, '{}'::jsonb) end;
    pdata := coalesce(p->'data', '{}'::jsonb);
    live := case when k = '' then null else d.data->'riotLive'->k end;
    out_accounts := out_accounts || jsonb_build_object(k, jsonb_strip_nulls(jsonb_build_object(
      'riotId', case when public.vw_on(sec, 'riotId', allm) then p->>'riotId' end,
      'region', case when public.vw_on(sec, 'riotId', allm) then live->>'region' end,
      -- 37.0: the card, title and level of every account, not only the one that was
      -- open last. Riot says 0 when a level is hidden: that is no level.
      'gear', case when public.vw_on(sec, 'level', allm) then jsonb_strip_nulls(jsonb_build_object(
                 'card', coalesce(nullif(p->'identity'->>'card', ''), nullif(live->'gear'->>'card', ''), pdata->'gearSnapshot'->>'card'),
                 'title', coalesce(nullif(p->'identity'->>'title', ''), nullif(live->'gear'->>'title', ''), pdata->'gearSnapshot'->>'title'),
                 'level', coalesce(nullif(p->'identity'->>'level', '0'), nullif(live->'gear'->>'level', '0'))::int)) end,
      'stats', case when public.vw_on(sec, 'rank', allm) or public.vw_on(sec, 'ranked', allm) or public.vw_on(sec, 'matches', allm)
                      or public.vw_on(sec, 'combat', allm) or public.vw_on(sec, 'premier', allm) then jsonb_strip_nulls(jsonb_build_object(
                 'rank', case when public.vw_on(sec, 'rank', allm) then live->'stats'->'rank' end,
                 'acts', case when public.vw_on(sec, 'ranked', allm) then live->'stats'->'acts' end,
                 'combat', case when public.vw_on(sec, 'combat', allm) then live->'stats'->'combat' end,
                 'premier', case when public.vw_on(sec, 'premier', allm) then live->'stats'->'premier' end,
                 'matches', case when public.vw_on(sec, 'matches', allm) then live->'stats'->'matches' end,
                 'rrHistory', case when public.vw_on(sec, 'rank', allm) then live->'stats'->'rrHistory' end)) end,
      'store', jsonb_strip_nulls(jsonb_build_object(
                 'day', live->'store'->'day', 'dailyEnds', live->'store'->'dailyEnds',
                 'daily', case when public.vw_on(sec, 'daily', allm) then live->'store'->'daily' end,
                 'night', case when public.vw_on(sec, 'night', allm) then live->'store'->'night' end,
                 'accessories', case when public.vw_on(sec, 'accessories', allm) then live->'store'->'accessories' end,
                 'bundles', case when public.vw_on(sec, 'storeBundles', allm) then live->'store'->'bundles' end)),
      'calendar', case when public.vw_on(sec, 'calendar', allm) then live->'calendar' end,
      'wallet', case when public.vw_on(sec, 'wallet', allm) then live->'wallet' end,
      'passes', case when public.vw_on(sec, 'pass', allm) then live->'passes' end,
      'missions', case when public.vw_on(sec, 'missions', allm) then live->'missions' end,
      'owned', (select jsonb_agg(x) from jsonb_array_elements_text(coalesce(pdata->'owned', '[]'::jsonb)) x where
                 (public.vw_on(sec, 'skins', allm) and position(':' in x) = 0)
                 or (public.vw_on(sec, 'sprays', allm) and x like 'sprays:%')
                 or (public.vw_on(sec, 'cards', allm) and x like 'playercards:%')
                 or (public.vw_on(sec, 'buddies', allm) and x like 'buddies:%')
                 or (public.vw_on(sec, 'flex', allm) and (x like 'flex:%' or x like 'flexes:%'))
                 or (public.vw_on(sec, 'titles', allm) and (x like 'titles:%' or x like 'playertitles:%'))
                 or (public.vw_on(sec, 'bundles', allm) and x like 'bundles:%')
                 or (public.vw_on(sec, 'agents', allm) and x like 'agents:%')),
      'value', case when public.vw_on(sec, 'value', allm) then true end,
      -- 37.0: hidden matches stay hidden: no button to them either.
      'noMatches', case when not public.vw_on(sec, 'matches', allm) then true end,
      'wishlist', case when public.vw_on(sec, 'wishlist', allm) then pdata->'wishlist' end,
      'priority', case when public.vw_on(sec, 'priority', allm) then pdata->'priority' end,
      'plans', case when public.vw_on(sec, 'plan', allm) then pdata->'buyingPlans' end,
      'favorites', case when public.vw_on(sec, 'favorites', allm) then pdata->'favorites' end,
      'loadouts', case when public.vw_on(sec, 'loadouts', allm) then pdata->'loadouts' end,
      'gearPresets', case when public.vw_on(sec, 'loadouts', allm) then pdata->'gearPresets' end,
      'gearSnapshot', case when public.vw_on(sec, 'gear', allm) then pdata->'gearSnapshot' end,
      'tierLists', case when public.vw_on(sec, 'tierlists', allm) then pdata->'tierLists' end,
      'customLists', case when public.vw_on(sec, 'lists', allm) then pdata->'customLists' end,
      'purchases', case when public.vw_on(sec, 'purchases', allm) then pdata->'purchases' end
    )));
  end loop;
  sec := base;

  return jsonb_build_object(
    'v', 37,
    -- v8 (website v73 / app 13.1): when the VALOWISH account was made, and its badges.
    'joined', (select u.created_at from auth.users u where u.id = d.user_id),
    'badges', public.vw_badges(d.user_id),
    'name', public.vw_name(d.data),
    'updated_at', d.updated_at,
    'ratings', ratings,
    'order', case when only_key is null then coalesce(d.data->'share'->'order', '[]'::jsonb) else jsonb_build_array(only_key) end,
    'username', case when own or (only_key is null and coalesce((d.data->'share'->>'byName')::boolean, false)) then (select split_part(u.email, '@', 1) from auth.users u where u.id = d.user_id) end,
    'accounts', out_accounts);
end;
$$;
revoke all on function public.vw_share_build2(uuid, jsonb, timestamptz, text, boolean) from public, anon, authenticated;

select 'ok' as v37;
