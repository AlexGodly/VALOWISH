-- VALOWISH 38.0. One small new table (who blocked whom), nothing copied.
-- 1) Profiles follow the layout their owner made: tabs, their order, the overview's
--    sections. What a hidden tab held never leaves the server.
-- 2) Blocking, in both directions: profiles, search, friends, gifts, trades,
--    party invites, the market, leaderboards and matches.

create table if not exists public.vw_blocks (
  blocker uuid not null references auth.users(id) on delete cascade,
  blocked uuid not null references auth.users(id) on delete cascade,
  at timestamptz not null default now(),
  primary key (blocker, blocked)
);
alter table public.vw_blocks enable row level security;
revoke all on public.vw_blocks from anon, authenticated;
create index if not exists vw_blocks_blocked on public.vw_blocks (blocked);

create or replace function public.vw_is_blocked(a uuid, b uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.vw_blocks where (blocker = a and blocked = b) or (blocker = b and blocked = a));
$$;
revoke all on function public.vw_is_blocked(uuid, uuid) from public, anon, authenticated;

-- Everyone you blocked and everyone who blocked you.
create or replace function public.vw_hidden_ids()
returns uuid[] language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(case when blocker = auth.uid() then blocked else blocker end), '{}'::uuid[])
  from public.vw_blocks where auth.uid() is not null and (blocker = auth.uid() or blocked = auth.uid());
$$;
revoke all on function public.vw_hidden_ids() from public, anon, authenticated;

create or replace function public.vw_block(username text, block boolean)
returns text language plpgsql security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
  them uuid := public.vw_user_id(username);
  t public.vw_trades;
begin
  if me is null then return 'login'; end if;
  if them is null then return 'missing'; end if;
  if them = me then return 'self'; end if;
  if not block then
    delete from public.vw_blocks where blocker = me and blocked = them;
    return 'ok';
  end if;
  if (select count(*) from public.vw_blocks where blocker = me) >= 500 then return 'limit'; end if;
  insert into public.vw_blocks (blocker, blocked) values (me, them) on conflict do nothing;
  delete from public.vw_friend_requests where (from_id = me and to_id = them) or (from_id = them and to_id = me);
  -- Open trades end, and what was put aside for them goes back to its owner.
  for t in select * from public.vw_trades where (from_user = me and to_user = them) or (from_user = them and to_user = me) for update loop
    delete from public.vw_trades where id = t.id;
    insert into public.vw_inbox (user_id, cards, coins, note, info) values (t.from_user, t.give, t.give_coins, 'A trade offer ended',
      jsonb_build_object('t', 'trade_no', 'from', public.vw_uname(case when t.from_user = me then them else me end)));
  end loop;
  delete from public.vw_inbox where user_id = me and info->>'t' = 'party' and info->>'from' = public.vw_uname(them);
  return 'ok';
end;
$$;
revoke all on function public.vw_block(text, boolean) from public, anon;
grant execute on function public.vw_block(text, boolean) to authenticated;

-- Gifts, invites and trade offers between them stop here, whatever sends them.
create or replace function public.vw_block_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_table_name = 'vw_trades' then
    if public.vw_is_blocked(new.from_user, new.to_user) then raise exception 'They can''t get trades from you'; end if;
  elsif auth.uid() is not null and auth.uid() <> new.user_id
    and (new.info->>'t' in ('gift', 'party') or (new.info is null and new.note like 'Gift from @%'))
    and public.vw_is_blocked(auth.uid(), new.user_id) then
    raise exception 'They can''t get this from you';
  end if;
  return new;
end;
$$;
revoke all on function public.vw_block_guard() from public, anon, authenticated;
drop trigger if exists vw_block_guard on public.vw_trades;
create trigger vw_block_guard before insert on public.vw_trades for each row execute function public.vw_block_guard();
drop trigger if exists vw_block_guard on public.vw_inbox;
create trigger vw_block_guard before insert on public.vw_inbox for each row execute function public.vw_block_guard();

create or replace function public.vw_friend_send(username text)
returns text language plpgsql security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
  them uuid := public.vw_user_id(username);
begin
  if me is null then return 'login'; end if;
  if them is null then return 'missing'; end if;
  if them = me then return 'self'; end if;
  if public.vw_is_blocked(me, them) then return 'blocked'; end if;
  if exists (select 1 from public.vw_friend_requests where from_id = them and to_id = me) then
    update public.vw_friend_requests set accepted = true where from_id = them and to_id = me;
    return 'accepted';
  end if;
  if exists (select 1 from public.vw_friend_requests where from_id = me and to_id = them) then return 'sent'; end if;
  if (select count(*) from public.vw_friend_requests where from_id = me and not accepted) >= 200 then return 'limit'; end if;
  insert into public.vw_friend_requests (from_id, to_id) values (me, them);
  return 'sent';
end;
$$;

create or replace function public.vw_friends()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
begin
  if me is null then return '{"friends":[],"incoming":[],"sent":[]}'::jsonb; end if;
  return jsonb_build_object(
    'friends', coalesce((select jsonb_agg(public.vw_user_card(case when r.from_id = me then r.to_id else r.from_id end) || jsonb_build_object('since', r.created_at) order by r.created_at desc)
      from public.vw_friend_requests r where r.accepted and (r.from_id = me or r.to_id = me)), '[]'::jsonb),
    'incoming', coalesce((select jsonb_agg(public.vw_user_card(r.from_id) || jsonb_build_object('since', r.created_at) order by r.created_at desc)
      from public.vw_friend_requests r where not r.accepted and r.to_id = me), '[]'::jsonb),
    'sent', coalesce((select jsonb_agg(public.vw_user_card(r.to_id) || jsonb_build_object('since', r.created_at) order by r.created_at desc)
      from public.vw_friend_requests r where not r.accepted and r.from_id = me), '[]'::jsonb),
    'blocked', coalesce((select jsonb_agg(public.vw_user_card(b.blocked) || jsonb_build_object('since', b.at) order by b.at desc)
      from public.vw_blocks b where b.blocker = me), '[]'::jsonb)
  );
end;
$$;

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
      and u.id <> all ((select public.vw_hidden_ids())::uuid[])
    limit 20
  ) s;
  return res;
end;
$$;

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
      v.user_id <> all ((select public.vw_hidden_ids())::uuid[]) and
      coalesce((v.data->'share'->>'all')::boolean, false)
      and coalesce((v.data->'share'->>'on')::boolean, false)
      and coalesce((v.data->'share'->>'findable')::boolean, true)
      and coalesce((v.data->'share'->'accounts'->>q.id)::boolean, true)
      and coalesce(v.data->'share'->'perRiot'->q.id->>'show', 'profile') = 'profile')
    order by q.id, u.created_at) x
  where x.link is not null;
$$;

create or replace function public.vw_riot_owner(riot_puuid text)
returns text language sql stable security definer set search_path = '' as $$
  select case when coalesce((v.data->'share'->>'byName')::boolean, false) then split_part(u.email, '@', 1) else v.data->'share'->>'id' end
  from public.valowish_data v join auth.users u on u.id = v.user_id
  where riot_puuid is not null and char_length(riot_puuid) = 36 and v.data->'riotProfiles' ? riot_puuid
    and coalesce((v.data->'share'->>'on')::boolean, false)
    and coalesce((v.data->'share'->>'findable')::boolean, true)
    and coalesce((v.data->'share'->'accounts'->>riot_puuid)::boolean, true)
    and coalesce(v.data->'share'->'perRiot'->riot_puuid->>'show', 'profile') = 'profile'
    and u.id <> all ((select public.vw_hidden_ids())::uuid[])
  order by u.created_at limit 1;
$$;

CREATE OR REPLACE FUNCTION public.vw_collector_search(q text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(public.vw_collector_card(u.id) order by split_part(u.email, '@', 1)), '[]'::jsonb)
  from (select u.id, u.email from public.valowish_data v join auth.users u on u.id = v.user_id
        where q is not null and char_length(trim(q)) >= 2 and char_length(q) <= 40
          and u.email like '%@users.valowish.app'
          and split_part(u.email, '@', 1) like '%' || replace(replace(lower(trim(q)), '%', ''), '_', '\_') || '%'
          and (public.vw_mg(v.data) <> '{}'::jsonb or public.vw_cb(v.data) <> '{}'::jsonb)
          and not coalesce((public.vw_cb(v.data)->>'private')::boolean, false)
          and not (coalesce((v.data->'share'->>'all')::boolean, false) and not coalesce((v.data->'share'->>'on')::boolean, true))
          and u.id <> all ((select public.vw_hidden_ids())::uuid[])
        limit 20) u;
$function$;

CREATE OR REPLACE FUNCTION public.vw_top_scores(game text)
 RETURNS TABLE(username text, best integer, pfp text, badges jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select split_part(u.email, '@', 1), g.best, public.vw_pfp(v.data), public.vw_badges(u.id)
  from public.vw_game_scores g join auth.users u on u.id = g.user_id
  left join public.valowish_data v on v.user_id = g.user_id
  where g.game = vw_top_scores.game and g.user_id <> all ((select public.vw_hidden_ids())::uuid[])
  order by g.best desc, g.updated_at asc
  limit 50;
$function$;

CREATE OR REPLACE FUNCTION public.vw_top_stat(stat text)
 RETURNS TABLE(username text, best integer, pfp text, badges jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select split_part(u.email, '@', 1),
         case when stat = 'level' then floor(sqrt(public.vw_xp(v.data) / 4000))::int + 1
              else coalesce((public.vw_mg(v.data)->>'coins')::int, 0) end as best,
         public.vw_pfp(v.data), public.vw_badges(u.id)
  from public.valowish_data v join auth.users u on u.id = v.user_id
  where stat in ('wishcoins', 'level')
    and u.email like '%@users.valowish.app'
    and public.vw_xp(v.data) > 0
    and u.id <> all ((select public.vw_hidden_ids())::uuid[])
    and not coalesce((public.vw_cb(v.data)->>'private')::boolean, false)
  order by 2 desc, public.vw_xp(v.data) desc
  limit 50;
$function$;

CREATE OR REPLACE FUNCTION public.vw_market_top(by text DEFAULT 'sold'::text, period text DEFAULT 'week'::text, lim integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(x), '[]'::jsonb) from (
    select jsonb_build_object('u', public.vw_uname(p.user_id),
      'sold', case when period = 'week' then (case when p.wk = date_trunc('week', now())::date then p.sold_w else 0 end) else p.sold end,
      'earned', case when period = 'week' then (case when p.wk = date_trunc('week', now())::date then p.earned_w else 0 end) else p.earned end,
      'listings', (select count(*) from public.vw_market m where m.seller = p.user_id),
      'name', nullif(v.data->>'name', ''), 'pfp', public.vw_pfp(v.data), 'bg', nullif(left(coalesce(v.data->>'collectorBg', ''), 80), '')) x
    from public.vw_market_people p left join public.valowish_data v on v.user_id = p.user_id
    where p.user_id <> all ((select public.vw_hidden_ids())::uuid[]) and case when period = 'week' then p.wk = date_trunc('week', now())::date and p.sold_w > 0 else p.sold > 0 end
    order by
      case when by = 'earned' then (case when period = 'week' then p.earned_w else p.earned end) else (case when period = 'week' then p.sold_w else p.sold end) end desc,
      case when by = 'earned' then (case when period = 'week' then p.sold_w else p.sold end) else (case when period = 'week' then p.earned_w else p.earned end) end desc
    limit least(greatest(lim, 1), 50)
  ) s;
$function$;

CREATE OR REPLACE FUNCTION public.vw_market_search2(q text, kinds text[], sort text DEFAULT 'new'::text, min_price integer DEFAULT 0, max_price integer DEFAULT 1000000, lim integer DEFAULT 60, off integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(x), '[]'::jsonb) from (
    select jsonb_build_object('id', m.id, 'card', m.card, 'name', m.name, 'price', m.price, 'at', m.created_at,
                              'seller', public.vw_uname(m.seller), 'mine', m.seller = auth.uid()) x
    from public.vw_market m
    where m.seller <> all ((select public.vw_hidden_ids())::uuid[]) and (coalesce(q, '') = '' or m.name ilike '%' || replace(replace(left(q, 40), '%', ''), '_', '\_') || '%')
      and m.price between coalesce(min_price, 0) and coalesce(max_price, 1000000)
      and (coalesce(array_length(kinds, 1), 0) = 0 or exists (
        select 1 from unnest(kinds) k where
          (k = 'skins' and position(':' in m.card) = 0)
          or (k = 'val' and m.card not like 'tcg:%')
          or (k = 'tcg' and m.card like 'tcg:%')
          or (k not in ('skins', 'val', 'tcg') and m.card like k || ':%')))
    order by
      case when sort = 'cheap' then m.price end asc,
      case when sort = 'expensive' then m.price end desc,
      case when sort = 'name' then m.name end asc,
      m.created_at desc
    limit least(greatest(lim, 1), 200) offset greatest(off, 0)
  ) s;
$function$;

CREATE OR REPLACE FUNCTION public.vw_market_search3(q text, kinds text[], sort text DEFAULT 'new'::text, min_price integer DEFAULT 0, max_price integer DEFAULT 1000000, lim integer DEFAULT 60, off integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(x), '[]'::jsonb) from (
    select jsonb_build_object('id', m.id, 'card', m.card, 'name', m.name, 'price', m.price, 'at', m.created_at,
                              'seller', public.vw_uname(m.seller), 'mine', false) x
    from public.vw_market m
    where m.seller is distinct from auth.uid() and m.seller <> all ((select public.vw_hidden_ids())::uuid[])
      and (coalesce(q, '') = '' or m.name ilike '%' || replace(replace(left(q, 40), '%', ''), '_', '\_') || '%' or public.vw_uname(m.seller) ilike replace(replace(left(q, 40), '%', ''), '_', '\_') || '%')
      and m.price between coalesce(min_price, 0) and coalesce(max_price, 1000000)
      and (coalesce(array_length(kinds, 1), 0) = 0 or exists (
        select 1 from unnest(kinds) k where
          (k = 'skins' and position(':' in m.card) = 0)
          or (k = 'val' and m.card not like 'tcg:%')
          or (k = 'tcg' and m.card like 'tcg:%')
          or (k not in ('skins', 'val', 'tcg') and m.card like k || ':%')))
    order by
      case when sort = 'cheap' then m.price end asc,
      case when sort = 'expensive' then m.price end desc,
      case when sort = 'name' then m.name end asc,
      case when sort = 'old' then m.created_at end asc,
      m.created_at desc
    limit least(greatest(lim, 1), 200) offset greatest(off, 0)
  ) s;
$function$;

CREATE OR REPLACE FUNCTION public.vw_board_find(board text, q text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object('username', a.username, 'best', a.best, 'rank', a.rnk, 'total', a.total,
                                               'pfp', public.vw_pfp(v.data), 'badges', public.vw_badges(u.id)) order by a.rnk), '[]'::jsonb)
  from (select * from public.vw_board_all(board) where coalesce(q, '') <> '' and username ilike '%' || q || '%' order by rnk limit 20) a
  join auth.users u on lower(u.email) = a.username || '@users.valowish.app'
  left join public.valowish_data v on v.user_id = u.id
  where u.id <> all ((select public.vw_hidden_ids())::uuid[]);
$function$;

-- The layout someone gave their profile. Hiding their cards is the same switch as
-- before, so older versions follow it too.
create or replace function public.vw_layout(d jsonb)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_strip_nulls(jsonb_build_object(
    'tabs', s->'tabs', 'home', s->'home', 'blocks', s->'blocks', 'fold', s->'fold',
    'blocksOff', case when jsonb_typeof(s->'blocksOff') = 'array' then s->'blocksOff' else '[]'::jsonb end,
    'tabsOff', (case when jsonb_typeof(s->'tabsOff') = 'array' then (s->'tabsOff') - 'cards' else '[]'::jsonb end)
      || case when coalesce((public.vw_cb(d)->>'private')::boolean, false) then '["cards"]'::jsonb else '[]'::jsonb end))
  from (select case when jsonb_typeof(d->'share') = 'object' then d->'share' else '{}'::jsonb end as s) x;
$$;
revoke all on function public.vw_layout(jsonb) from public, anon, authenticated;

-- What a Riot account shows once hidden tabs and sections are taken out. Someone
-- who hides both tabs shows no account at all.
create or replace function public.vw_trim(a jsonb, lay jsonb)
returns jsonb language plpgsql immutable set search_path = '' as $$
declare
  b jsonb := lay->'blocksOff';
  r jsonb := a;
begin
  -- The VALORANT tab shows everything there is.
  if not (lay->'tabsOff') ? 'valorant' then return a; end if;
  if (lay->'tabsOff') ? 'overview' then return null; end if;
  r := r - array['calendar', 'gearSnapshot', 'gearPresets', 'loadouts', 'wishlist', 'priority', 'plans', 'tierLists', 'customLists', 'purchases', 'passes', 'missions'];
  if b ? 'totals' then r := r - array['wallet', 'value']; end if;
  if b ? 'totals' and b ? 'skins' then r := r - 'owned'; end if;
  if b ? 'stores' then r := r - 'store'; end if;
  if b ? 'favorites' then r := r - 'favorites'; end if;
  if jsonb_typeof(r->'store') = 'object' then r := jsonb_set(r, '{store}', (r->'store') - array['accessories', 'bundles']); end if;
  if jsonb_typeof(r->'stats') = 'object' then
    r := jsonb_set(r, '{stats}', (r->'stats') - array['acts', 'combat', 'premier', 'rrHistory']
      - case when b ? 'matches' then array['matches'] else '{}'::text[] end
      - case when b ? 'ranks' and b ? 'accounts' then array['rank'] else '{}'::text[] end);
  end if;
  if b ? 'matches' then r := r || '{"noMatches": true}'::jsonb; end if;
  return r;
end;
$$;
revoke all on function public.vw_trim(jsonb, jsonb) from public, anon, authenticated;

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
  lay jsonb := public.vw_layout(d_data);
  one jsonb;
begin
  select d_user as user_id, d_data as data, d_updated as updated_at into d;
  -- 38.0: your own profile looks like it does to everyone else.
  sec := coalesce(d.data->'share'->'sections', '{}'::jsonb);
  allm := allm or own;
  -- New in v7: shares made before follow their old switches.
  if not allm and not (sec ? 'gear') then sec := sec || jsonb_build_object('gear', coalesce((sec->>'loadouts')::boolean, true)); end if;
  if not allm and not (sec ? 'matches') then sec := sec || jsonb_build_object('matches', coalesce((sec->>'combat')::boolean, true)); end if;
  acc := coalesce(d.data->'share'->'accounts', '{}'::jsonb);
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
    sec := base || coalesce(d.data->'share'->'accSections'->k, '{}'::jsonb);
    pdata := coalesce(p->'data', '{}'::jsonb);
    live := case when k = '' then null else d.data->'riotLive'->k end;
    one := jsonb_strip_nulls(jsonb_build_object(
      -- 38.0: when this account was last read from Riot.
      'at', live->'at',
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
    ));
    -- A link to one Riot account only has no layout.
    if only_key is null then one := public.vw_trim(one, lay); end if;
    if one is not null then out_accounts := out_accounts || jsonb_build_object(k, one); end if;
  end loop;
  sec := base;

  return jsonb_build_object(
    'v', 38,
    -- v8 (website v73 / app 13.1): when the VALOWISH account was made, and its badges.
    'joined', (select u.created_at from auth.users u where u.id = d.user_id),
    'badges', public.vw_badges(d.user_id),
    'name', public.vw_name(d.data),
    'updated_at', d.updated_at,
    'ratings', case when only_key is null and (lay->'tabsOff') ? 'valorant' then null else ratings end,
    'order', case when only_key is null then coalesce(d.data->'share'->'order', '[]'::jsonb) else jsonb_build_array(only_key) end,
    'username', case when own or (only_key is null and coalesce((d.data->'share'->>'byName')::boolean, false)) then (select split_part(u.email, '@', 1) from auth.users u where u.id = d.user_id) end,
    'accounts', out_accounts);
end;
$$;
revoke all on function public.vw_share_build2(uuid, jsonb, timestamptz, text, boolean) from public, anon, authenticated;

create or replace function public.vw_profile(link text, own boolean default false)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  res jsonb;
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
  -- 38.0: blocked. Whoever was blocked sees a private profile, nothing more.
  if auth.uid() is not null and auth.uid() <> d.user_id then
    if exists (select 1 from public.vw_blocks b where b.blocker = auth.uid() and b.blocked = d.user_id) then
      return (head - '{badges,bg}'::text[]) || jsonb_build_object('username', d.uname, 'blocked', true);
    elsif public.vw_is_blocked(auth.uid(), d.user_id) then
      if how <> 'name' and not (allm and on_) then return null; end if;
      return head || '{"private": true}'::jsonb;
    end if;
  end if;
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
  select head || jsonb_strip_nulls(jsonb_build_object(
    'share', sh, 'layout', public.vw_layout(d.data),
    'cards', case when head ? 'username' then public.vw_cards_of(d.user_id, x, d.created_at, false)
                  else public.vw_cards_of(d.user_id, x, d.created_at, false) - 'username' end)) into res
  -- Private or not, you see your own the way it looks.
  from (select case when mine and jsonb_typeof(d.data->'share') = 'object' then jsonb_set(d.data, '{share,on}', 'true') else d.data end as x) q;
  return res;
end;
$$;

-- 3) Badges: the ones you switched off never leave the server, the rest come in
--    your order. You still see all of yours where you choose them.
create or replace function public.vw_badges(uid uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  with me as (
    select nullif(v.data->>'badge', '') as p,
           case when jsonb_typeof(v.data->'badgesOff') = 'array' then v.data->'badgesOff' else '[]'::jsonb end as off,
           case when jsonb_typeof(v.data->'badgeOrder') = 'array' then v.data->'badgeOrder' else '[]'::jsonb end as ord
      from public.valowish_data v where v.user_id = uid)
  select coalesce(jsonb_agg(ub.badge order by (ub.badge = (select p from me)) desc nulls last,
                            (select o.n from me, jsonb_array_elements_text(me.ord) with ordinality as o(b, n) where o.b = ub.badge limit 1) nulls last,
                            ub.given_at, ub.badge), '[]'::jsonb)
    from public.vw_user_badges ub
   where ub.user_id = uid and not coalesce((select me.off ? ub.badge from me), false);
$$;
revoke all on function public.vw_badges(uuid) from public, anon, authenticated;

create or replace function public.vw_my_badges()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(ub.badge order by ub.given_at, ub.badge), '[]'::jsonb) from public.vw_user_badges ub where ub.user_id = auth.uid();
$$;
revoke all on function public.vw_my_badges() from public, anon;
grant execute on function public.vw_my_badges() to authenticated;

select 'ok' as v38;
