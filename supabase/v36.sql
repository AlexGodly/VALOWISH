-- VALOWISH 36.0: one profile. Everything a person shows (their Riot accounts,
-- their cards, their name) comes from one call, read live from their one row:
-- nothing is copied.
--
-- data->'share' = {all: the person has seen the 36.0 notice (new sections are
--   shown unless hidden), on, byName, id, sections: {key: bool},
--   accounts: {puuid: bool}, accSections: {puuid: {key: false}}, perRiot, order}
-- Until someone has seen the notice, their profile shows exactly what it did.

create or replace function public.vw_on(sec jsonb, k text, dflt boolean)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce((sec->>k)::boolean, dflt);
$$;
revoke all on function public.vw_on(jsonb, text, boolean) from public, anon, authenticated;

-- The name a person chose. Empty when there is none (apps show the username).
-- Nobody can pass for VALOWISH or an admin, and someone who hid their name
-- before 36.0 keeps it hidden until they have seen the notice.
create or replace function public.vw_name(d jsonb)
returns text language sql immutable set search_path = '' as $$
  select case when n = '' or (not coalesce((d->'share'->>'all')::boolean, false) and not coalesce((d->'share'->'sections'->>'riotId')::boolean, true)) or regexp_replace(lower(n), '[^a-z]', '', 'g') ~ '(valowish|^admin|admin$|administrator|moderator|riotgames)' then null else n end
  from (select left(trim(regexp_replace(coalesce(d->>'name', ''), '[[:cntrl:]\u200b-\u200f\u202a-\u202e\u2060-\u206f]+', '', 'g')), 24) as n) x;
$$;
revoke all on function public.vw_name(jsonb) from public, anon, authenticated;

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
      'gear', case when public.vw_on(sec, 'level', allm) then live->'gear' end,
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
    'v', 36,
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

create or replace function public.vw_share_build(d_user uuid, d_data jsonb, d_updated timestamptz, only_key text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select public.vw_share_build2(d_user, d_data, d_updated, only_key, false);
$$;
revoke all on function public.vw_share_build(uuid, jsonb, timestamptz, text) from public, anon, authenticated;

-- The card side of a profile, without the parts its owner hides.
create or replace function public.vw_cards_of(u_id uuid, d jsonb, joined timestamptz, own boolean)
returns jsonb language sql stable security definer set search_path = '' as $$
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
      'games', public.vw_mg(d)->'games',
      'streak', public.vw_mg(d)->'streak',
      'counts', public.vw_mg(d)->'counts',
      'bg', public.vw_bg(d),
      'cpfp', public.vw_pfp(d),
      'cards', case when jsonb_typeof(public.vw_cb(d)->'cards') = 'object' then public.vw_cb(d)->'cards' else '{}'::jsonb end,
      'recent', public.vw_cb(d)->'recent')))
      - case when own or public.vw_on(s.sec, 'colCards', true) then '{}'::text[] else array['cards', 'recent', 'unique'] end
      - case when own or public.vw_on(s.sec, 'colCoins', true) then '{}'::text[] else array['coins', 'earned'] end
      - case when own or public.vw_on(s.sec, 'colStats', true) then '{}'::text[] else array['games', 'counts', 'streak', 'checkIn', 'packs'] end
      || case when own or public.vw_on(s.sec, 'colMarket', true) then '{}'::jsonb else '{"noMarket": true}'::jsonb end
    end
  from (select case when jsonb_typeof(d->'share'->'sections') = 'object' then d->'share'->'sections' else '{}'::jsonb end as sec) s;
$$;
revoke all on function public.vw_cards_of(uuid, jsonb, timestamptz, boolean) from public, anon, authenticated;

create or replace function public.vw_collector(uname text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when c is null then null else c || case when c ? 'cards' then '{}'::jsonb else '{"cards": {}}'::jsonb end end
  from (select public.vw_cards_of(u.id, v.data, u.created_at, coalesce(auth.uid() = u.id, false)) as c
    from auth.users u join public.valowish_data v on v.user_id = u.id
    where uname is not null and u.email = lower(trim(uname)) || '@users.valowish.app') x;
$$;
revoke all on function public.vw_collector(text) from public;
grant execute on function public.vw_collector(text) to anon, authenticated;

-- One profile, by username, by its random link, or by an old Riot page link.
-- [own]: you, looking at your own: nothing is left out.
create or replace function public.vw_profile(link text, own boolean default false)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  d record;
  s jsonb;
  how text := 'id';
  focus text;
  allm boolean;
  on_ boolean;
  mine boolean;
  head jsonb;
  sh jsonb;
begin
  if link is null or char_length(link) not between 3 and 40 then return null; end if;
  select v.user_id, v.data, v.updated_at, split_part(u.email, '@', 1) as uname, u.created_at into d
    from public.valowish_data v join auth.users u on u.id = v.user_id
    where v.data->'share'->>'id' = link and coalesce((v.data->'share'->>'on')::boolean, false) limit 1;
  if not found then
    how := 'name';
    select u.id as user_id, coalesce(v.data, '{}'::jsonb) as data, v.updated_at, split_part(u.email, '@', 1) as uname, u.created_at into d
      from auth.users u left join public.valowish_data v on v.user_id = u.id
      where u.email = lower(trim(link)) || '@users.valowish.app' limit 1;
  end if;
  if not found and char_length(link) >= 8 then
    how := 'riot';
    select v.user_id, v.data, v.updated_at, split_part(u.email, '@', 1) as uname, u.created_at into d
      from public.valowish_data v join auth.users u on u.id = v.user_id, jsonb_each(case when jsonb_typeof(v.data->'share'->'perRiot') = 'object' then v.data->'share'->'perRiot' else '{}'::jsonb end) e
      where e.value->>'id' = link and coalesce((e.value->>'on')::boolean, false) and v.data->'riotProfiles' ? e.key limit 1;
    if found then
      select e.key into focus from jsonb_each(d.data->'share'->'perRiot') e where e.value->>'id' = link limit 1;
    end if;
  end if;
  if d.user_id is null then return null; end if;
  mine := own and auth.uid() is not null and auth.uid() = d.user_id;
  s := case when jsonb_typeof(d.data->'share') = 'object' then d.data->'share' else '{}'::jsonb end;
  allm := coalesce((s->>'all')::boolean, false);
  on_ := coalesce((s->>'on')::boolean, allm);
  head := jsonb_strip_nulls(jsonb_build_object(
    'username', case when mine or how = 'name' or coalesce((s->>'byName')::boolean, false) then d.uname end,
    'name', public.vw_name(d.data), 'pfp', public.vw_pfp(d.data), 'bg', public.vw_bg(d.data),
    'badges', public.vw_badges(d.user_id), 'joined', d.created_at, 'updated_at', d.updated_at, 'focus', focus));
  -- Someone who gave out only one Riot account's page still shows only that.
  if how = 'riot' and not (allm and on_) then
    return (head - '{username,name,pfp,bg,badges,joined}'::text[]) || jsonb_build_object('riotOnly', true, 'share', public.vw_share_build2(d.user_id, d.data, d.updated_at, focus, false) - '{name,username,badges,joined}'::text[]);
  end if;
  -- Before the notice, a random link shows what it always did.
  if how = 'id' and not allm then
    return (head - '{pfp,bg}'::text[]) || jsonb_build_object('share', public.vw_share_build2(d.user_id, d.data, d.updated_at, null, false));
  end if;
  if not mine and allm and not on_ then return head || '{"private": true}'::jsonb; end if;
  if mine or (on_ and (how <> 'name' or coalesce((s->>'byName')::boolean, false))) then
    sh := public.vw_share_build2(d.user_id, d.data, d.updated_at, null, mine);
  end if;
  return head || jsonb_strip_nulls(jsonb_build_object(
    'share', sh,
    'cards', case when head ? 'username' then public.vw_cards_of(d.user_id, d.data, d.created_at, mine)
                  else public.vw_cards_of(d.user_id, d.data, d.created_at, mine) - 'username' end));
end;
$$;
revoke all on function public.vw_profile(text, boolean) from public;
grant execute on function public.vw_profile(text, boolean) to anon, authenticated;

-- Whose profile a Riot account opens: their link, only when they show it there.
create or replace function public.vw_riot_owner(riot_puuid text)
returns text language sql stable security definer set search_path = '' as $$
  select case when coalesce((v.data->'share'->>'byName')::boolean, false) then split_part(u.email, '@', 1) else v.data->'share'->>'id' end
  from public.valowish_data v join auth.users u on u.id = v.user_id
  where riot_puuid is not null and char_length(riot_puuid) = 36 and v.data->'riotProfiles' ? riot_puuid
    and coalesce((v.data->'share'->>'on')::boolean, false)
    and coalesce((v.data->'share'->>'findable')::boolean, true)
    and coalesce((v.data->'share'->'accounts'->>riot_puuid)::boolean, true)
    and coalesce(v.data->'share'->'perRiot'->riot_puuid->>'show', 'profile') = 'profile'
  order by u.created_at limit 1;
$$;
revoke all on function public.vw_riot_owner(text) from public;
grant execute on function public.vw_riot_owner(text) to anon, authenticated;

-- Names and pictures of the people on one screen, asked for together.
create or replace function public.vw_people(names text[])
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_object_agg(split_part(u.email, '@', 1), jsonb_strip_nulls(jsonb_build_object('n', public.vw_name(v.data), 'p', public.vw_pfp(v.data)))), '{}'::jsonb)
  from (select distinct lower(trim(x)) || '@users.valowish.app' as email from unnest(names[1:80]) x) q
  join auth.users u on u.email = q.email left join public.valowish_data v on v.user_id = u.id;
$$;
revoke all on function public.vw_people(text[]) from public;
grant execute on function public.vw_people(text[]) to anon, authenticated;

create or replace function public.vw_user_card(uid uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_strip_nulls(jsonb_build_object(
    'username', split_part(u.email, '@', 1),
    'name', public.vw_name(v.data),
    'pfp', public.vw_pfp(v.data),
    'bg', public.vw_bg(v.data),
    'page', coalesce((v.data->'share'->>'on')::boolean, false),
    'joined', u.created_at,
    'badges', public.vw_badges(u.id)
  ))
  from auth.users u left join public.valowish_data v on v.user_id = u.id
  where u.id = uid;
$$;
revoke all on function public.vw_user_card(uuid) from public, anon, authenticated;

-- Search finds usernames and names.
create or replace function public.search_valowish_users(q text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  res jsonb;
  w text;
begin
  if q is null or char_length(trim(q)) < 2 or char_length(q) > 40 then return '[]'::jsonb; end if;
  w := '%' || replace(replace(replace(lower(trim(q)), '\', ''), '%', ''), '_', '\_') || '%';
  select coalesce(jsonb_agg(x order by x->>'username'), '[]'::jsonb) into res from (
    select public.vw_user_card(u.id) || jsonb_build_object(
      'accounts', (select count(*) from jsonb_object_keys(case when jsonb_typeof(v.data->'riotProfiles') = 'object' then v.data->'riotProfiles' else '{}'::jsonb end) k
                   where coalesce((v.data->'share'->'accounts'->>k)::boolean, true))) x
    from public.valowish_data v join auth.users u on u.id = v.user_id
    where u.email like '%@users.valowish.app'
      and (split_part(u.email, '@', 1) like w or lower(public.vw_name(v.data)) like w)
      and coalesce((v.data->'share'->>'on')::boolean, false)
      and coalesce((v.data->'share'->>'byName')::boolean, false)
    limit 20
  ) s;
  return res;
end;
$$;
revoke all on function public.search_valowish_users(text) from public;
grant execute on function public.search_valowish_users(text) to anon, authenticated;

-- Friend requests arrive the moment they are sent, answered or taken back.
create or replace function public.vw_ping_friend()
returns trigger language plpgsql security definer set search_path = '' as $$
declare r record;
begin
  r := case when tg_op = 'DELETE' then old else new end;
  if tg_op = 'UPDATE' and new.accepted is not distinct from old.accepted then return null; end if;
  perform public.vw_ping('vwu-' || r.to_id);
  if tg_op <> 'INSERT' then perform public.vw_ping('vwu-' || r.from_id); end if;
  return null;
end;
$$;
revoke all on function public.vw_ping_friend() from public, anon, authenticated;
drop trigger if exists vw_friend_ping on public.vw_friend_requests;
create trigger vw_friend_ping after insert or update or delete on public.vw_friend_requests for each row execute function public.vw_ping_friend();

-- The phone's "anything new?" also knows names and friend requests.
create or replace function public.vw_peek(k text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'inbox', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 't', coalesce(i.info->>'t', ''), 'from', i.info->>'from', 'name', (select public.vw_name(v.data) from auth.users u join public.valowish_data v on v.user_id = u.id where u.email = (i.info->>'from') || '@users.valowish.app'), 'note', i.note, 'coins', i.coins, 'title', i.info->>'title', 'at', i.created_at) order by i.id desc), '[]'::jsonb)
              from (select * from public.vw_inbox where user_id = p.user_id and note not like '@admin:%' order by id desc limit 10) i),
    'trades', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'from', public.vw_uname(t.from_user), 'name', (select public.vw_name(v.data) from public.valowish_data v where v.user_id = t.from_user))), '[]'::jsonb)
               from (select * from public.vw_trades where to_user = p.user_id order by created_at desc limit 10) t),
    'friends', (select coalesce(jsonb_agg(jsonb_build_object('from', public.vw_uname(f.from_id), 'name', (select public.vw_name(v.data) from public.valowish_data v where v.user_id = f.from_id))), '[]'::jsonb)
               from (select * from public.vw_friend_requests where to_id = p.user_id and not accepted order by created_at desc limit 10) f),
    'casts', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'title', c.title, 'body', left(c.body, 120))), '[]'::jsonb)
              from (select * from public.vw_casts x where x.created_at > now() - interval '3 days' and public.vw_cast_for(x.audience, p.user_id) order by x.id desc limit 5) c))
  from public.vw_peek_keys p where char_length(k) = 64 and p.key = k;
$$;
revoke all on function public.vw_peek(text) from public;
grant execute on function public.vw_peek(text) to anon, authenticated;

select 'ok' as v36;
