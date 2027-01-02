-- VALOWISH 43.0. Small tables only: who got which Vault card this period (old
-- periods are cleared), and what admins set about cards (small texts). Nothing
-- of anyone's account is copied.

-- ---------------------------------------------------------------- shared stock
-- One of each for every 10 players, 2 at least.
create or replace function public.vw_shop_stock()
returns integer language sql stable security definer set search_path = '' as $$
  select greatest(2, ceil(count(*) / 10.0))::int from auth.users where email like '%@users.valowish.app';
$$;
revoke all on function public.vw_shop_stock() from public, anon, authenticated;

create or replace function public.vw_drop_today(d date)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('sold', public.vw_drop_state(d), 'stock', public.vw_shop_stock(),
    'plan', coalesce((select jsonb_object_agg(p.kind, p.items) from public.vw_drop_plan p where p.day = d), '{}'::jsonb));
$$;
revoke all on function public.vw_drop_today(date) from public;
grant execute on function public.vw_drop_today(date) to anon, authenticated;

-- The stock is the server's, whatever the app says.
create or replace function public.vw_drop_buy(d date, card text, stock integer)
returns boolean language plpgsql security definer set search_path = '' as $$
declare cur jsonb; n integer; k text := case when card like 'tcg:%' then 'games' else 'valorant' end; plan jsonb;
begin
  if auth.uid() is null then raise exception 'Log in to buy from the limited drop'; end if;
  if d <> (now() at time zone 'utc')::date or char_length(card) not between 3 and 120 then raise exception 'This drop is over'; end if;
  select p.items into plan from public.vw_drop_plan p where p.day = d and p.kind = k;
  if plan is not null then
    select (x->>'stock')::integer into n from jsonb_array_elements(plan) x where x->>'id' = card limit 1;
    if n is null then raise exception 'This card isn''t in the drop anymore'; end if;
  else n := public.vw_shop_stock(); end if;
  delete from public.vw_drop where day < d - 1;
  delete from public.vw_drop_plan where day < d - 1;
  insert into public.vw_drop (day) values (d) on conflict (day) do nothing;
  select coalesce(sold->card, '[]'::jsonb) into cur from public.vw_drop where day = d for update;
  if cur ? auth.uid()::text then raise exception 'You already got this one'; end if;
  if jsonb_array_length(cur) >= n then raise exception 'Sold out'; end if;
  update public.vw_drop set sold = jsonb_set(sold, array[card], cur || to_jsonb(auth.uid()::text)) where day = d;
  return true;
end;
$$;
revoke all on function public.vw_drop_buy(date, text, integer) from public, anon;
grant execute on function public.vw_drop_buy(date, text, integer) to authenticated;

create table if not exists public.vw_vault (
  period text not null check (period ~ '^[0-9]{4}-[0-9]{1,2}$'),
  item text not null check (char_length(item) between 3 and 160),
  user_id uuid not null references auth.users(id) on delete cascade,
  at timestamptz not null default now(),
  primary key (period, item, user_id)
);
alter table public.vw_vault enable row level security;
revoke all on public.vw_vault from anon, authenticated;

create or replace function public.vw_vault_state(p text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('stock', public.vw_shop_stock(), 'sold', coalesce((
    select jsonb_object_agg(t.item, jsonb_build_object('n', t.n, 'me', t.me)) from (
      select v.item, count(*) as n, coalesce(bool_or(v.user_id = auth.uid()), false) as me from public.vw_vault v where v.period = p group by v.item
    ) t), '{}'::jsonb));
$$;
revoke all on function public.vw_vault_state(text) from public;
grant execute on function public.vw_vault_state(text) to anon, authenticated;

create or replace function public.vw_vault_buy(p text, item text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare t date := (now() at time zone 'utc')::date; cur text := extract(year from t)::int || '-' || extract(month from t)::int;
begin
  if auth.uid() is null then raise exception 'Log in to buy from the Vault'; end if;
  -- Open in the first month of every two (January, March, May…).
  if extract(month from t)::int % 2 = 0 or p <> cur then raise exception 'The Vault is closed'; end if;
  perform pg_advisory_xact_lock(hashtext('vw_vault ' || item));
  delete from public.vw_vault v where v.period <> cur;
  if exists (select 1 from public.vw_vault v where v.period = p and v.item = vw_vault_buy.item and v.user_id = auth.uid()) then raise exception 'You already got this one'; end if;
  if (select count(*) from public.vw_vault v where v.period = p and v.item = vw_vault_buy.item) >= public.vw_shop_stock() then raise exception 'Sold out'; end if;
  insert into public.vw_vault (period, item, user_id) values (p, vw_vault_buy.item, auth.uid());
  return true;
end;
$$;
revoke all on function public.vw_vault_buy(text, text) from public, anon;
grant execute on function public.vw_vault_buy(text, text) to authenticated;

-- ---------------------------------------------------------------- what admins set about cards
create table if not exists public.vw_content (
  kind text not null check (kind in ('ban', 'crop', 'drop', 'game', 'card')),
  id text not null check (char_length(id) between 1 and 160),
  body jsonb not null default '{}'::jsonb check (octet_length(body::text) <= 40000),
  at timestamptz not null default now(),
  primary key (kind, id)
);
alter table public.vw_content enable row level security;
revoke all on public.vw_content from anon, authenticated;

create or replace function public.vw_content()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('kind', c.kind, 'id', c.id, 'body', c.body) order by c.at), '[]'::jsonb) from public.vw_content c;
$$;
revoke all on function public.vw_content() from public;
grant execute on function public.vw_content() to anon, authenticated;

create or replace function public.vw_admin_content_save(k text, i text, b jsonb)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  if b is null or jsonb_typeof(b) = 'null' then
    delete from public.vw_content c where c.kind = k and c.id = i;
    if k = 'game' then delete from public.vw_content c where c.kind = 'card' and c.body->>'game' = i; end if;
  else
    if (select count(*) from public.vw_content c where c.kind = k) >= 3000 then raise exception 'That is as many as there can be'; end if;
    insert into public.vw_content (kind, id, body) values (k, i, b)
    on conflict (kind, id) do update set body = excluded.body, at = case when excluded.kind = 'drop' then now() else public.vw_content.at end;
  end if;
  if k = 'ban' and b is not null then
    -- Back to their sellers, whose app pays for them like any other copy.
    insert into public.vw_inbox (user_id, cards, note, info)
    select m.seller, jsonb_agg(m.card), 'A card you were selling was taken out of the game', jsonb_build_object('t', 'ban') from public.vw_market m where m.card = i group by m.seller;
    delete from public.vw_market m where m.card = i;
  end if;
  insert into public.vw_app_settings (key, value, updated_at) values ('content', extract(epoch from clock_timestamp())::text, now())
  on conflict (key) do update set value = excluded.value, updated_at = now();
  return true;
end;
$$;
revoke all on function public.vw_admin_content_save(text, text, jsonb) from public, anon;
grant execute on function public.vw_admin_content_save(text, text, jsonb) to authenticated;

-- ---------------------------------------------------------------- the market
-- Cards are worth ten times more: prices up to 100,000,000.
alter table public.vw_market drop constraint if exists vw_market_price_check;
alter table public.vw_market add constraint vw_market_price_check check (price between 1 and 100000000);
do $do$
declare f record; src text;
begin
  for f in select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname in ('vw_market_list', 'vw_market_list_many', 'vw_market_search2', 'vw_market_search3', 'vw_market_search4') loop
    src := pg_get_functiondef(f.oid);
    if src ~ '\m1000000\M' then execute regexp_replace(src, '\m1000000\M', '100000000', 'g'); end if;
  end loop;
  -- The market keeps 5% of each sale, and the same two people selling a card
  -- to each other again within 30 days don't move what it is worth.
  src := pg_get_functiondef('public.vw_market_buy(uuid)'::regprocedure);
  if position('vw_fee' in src) = 0 then
    src := replace(src, 'declare m public.vw_market;', 'declare m public.vw_market; got integer; again boolean; /* vw_fee */');
    src := replace(src, 'if m.id is null then raise exception ''Someone else bought it first, or it was taken off the market''; end if;',
      'if m.id is null then raise exception ''Someone else bought it first, or it was taken off the market''; end if;
  got := m.price - ceil(m.price * 0.05)::int;
  again := exists (select 1 from public.vw_market_history h where h.card = m.card and h.at > now() - interval ''30 days''
    and ((h.buyer = auth.uid() and h.seller = m.seller) or (h.buyer = m.seller and h.seller = auth.uid())));');
    src := replace(src, 'values (m.seller, m.price, left(', 'values (m.seller, got, left(');
    src := replace(src, '''price'', m.price, ''from''', '''price'', got, ''from''');
    src := replace(src, 'insert into public.vw_market_sales (card, price) values (m.card, m.price);', 'if not again then insert into public.vw_market_sales (card, price) values (m.card, m.price); end if;');
    src := replace(src, 'values (m.seller, 1, m.price, w, 1, m.price)', 'values (m.seller, 1, got, w, 1, got)');
    src := replace(src, 'public.vw_market_people.earned + m.price', 'public.vw_market_people.earned + got');
    src := replace(src, 'public.vw_market_people.earned_w + m.price else m.price end', 'public.vw_market_people.earned_w + got else got end');
    if src !~ 'vw_fee' or src !~ 'if not again' or src !~ 'values \(m.seller, got, left' then raise exception 'vw_market_buy isn''t the version this expects'; end if;
    execute src;
  end if;
end;
$do$;

-- ---------------------------------------------------------------- leaderboards
-- New boards: VALORANT peak rank, most cards, most different cards and what
-- they are worth (one number the app writes). Read live; hidden parts stay out.
create or replace function public.vw_card_score(d jsonb, board text)
returns integer language sql stable security definer set search_path = '' as $$
  select case
    when coalesce(d->'share'->>'on', '') = 'false' or coalesce(d->'share'->'sections'->>'colCards', '') = 'false' or coalesce((c->>'private')::boolean, false) then null
    when board = 'cards' then (select least(2000000000, coalesce(sum(case when jsonb_typeof(e.value) = 'number' then greatest(0, (e.value)::text::numeric) else 0 end), 0))::int from jsonb_each(l) e)
    when board = 'unique' then (select count(*)::int from jsonb_each(l) e where jsonb_typeof(e.value) = 'number' and (e.value)::text::numeric > 0)
    when board = 'cardworth' and coalesce(d->'share'->'sections'->>'colCoins', '') <> 'false' and jsonb_typeof(c->'worth') = 'number' then least(2000000000, greatest(0, (c->>'worth')::numeric))::int
  end
  from (select public.vw_cb(d) as c, case when jsonb_typeof(public.vw_cb(d)->'cards') = 'object' then public.vw_cb(d)->'cards' else '{}'::jsonb end as l) x;
$$;
revoke all on function public.vw_card_score(jsonb, text) from public, anon, authenticated;

create or replace function public.vw_peak_score(d jsonb)
returns integer language sql stable security definer set search_path = '' as $$
  select case when coalesce(d->'share'->>'on', '') = 'false' or coalesce(d->'share'->'sections'->>'rank', '') = 'false' then null else (
    select max((r->>'peakTier')::numeric::int) * 10000
    from jsonb_each(case when jsonb_typeof(d->'riotLive') = 'object' then d->'riotLive' else '{}'::jsonb end) e
    cross join lateral (select e.value->'stats'->'rank' as r) x
    where jsonb_typeof(r->'peakTier') = 'number' and (r->>'peakTier')::numeric between 3 and 30
      and coalesce(d->'share'->'accounts'->>e.key, '') <> 'false'
      and coalesce(d->'share'->'accSections'->e.key->>'rank', '') <> 'false') end;
$$;
revoke all on function public.vw_peak_score(jsonb) from public, anon, authenticated;

-- Someone's number on a board that isn't level or WishCoins.
create or replace function public.vw_any_score(d jsonb, board text)
returns integer language sql stable security definer set search_path = '' as $$
  select case when board in ('cards', 'unique', 'cardworth') then public.vw_card_score(d, board) when board = 'peak' then public.vw_peak_score(d) else public.vw_val_score(d, board) end;
$$;
revoke all on function public.vw_any_score(jsonb, text) from public, anon, authenticated;

create or replace function public.vw_board_all(board text)
returns table (username text, best integer, rnk bigint, total bigint) language sql stable security definer set search_path = '' as $$
  with s as (
    select split_part(u.email, '@', 1) as username,
           case when board = 'level' then floor(sqrt(public.vw_xp(v.data) / 4000))::int + 1
                else least(2000000000, coalesce((public.vw_mg(v.data)->>'coins')::numeric, 0))::int end as best,
           public.vw_xp(v.data) as tie
    from public.valowish_data v join auth.users u on u.id = v.user_id
    where board in ('wishcoins', 'level')
      and u.email like '%@users.valowish.app'
      and public.vw_xp(v.data) > 0
      and not coalesce((public.vw_cb(v.data)->>'private')::boolean, false)
    union all
    select x.username, x.best, 0 from (
      select split_part(u.email, '@', 1) as username, public.vw_any_score(v.data, board) as best
      from public.valowish_data v join auth.users u on u.id = v.user_id
      where board in ('rank', 'worth', 'peak', 'cards', 'unique', 'cardworth') and u.email like '%@users.valowish.app'
    ) x where x.best > 0
    union all
    select split_part(u.email, '@', 1), g.best, -extract(epoch from g.updated_at)
    from public.vw_game_scores g join auth.users u on u.id = g.user_id
    where board not in ('wishcoins', 'level', 'rank', 'worth', 'peak', 'cards', 'unique', 'cardworth') and g.game = board
  )
  select username, best, row_number() over (order by best desc, tie desc, username), count(*) over () from s;
$$;
revoke all on function public.vw_board_all(text) from public, anon, authenticated;

create or replace function public.vw_top_stat(stat text)
returns table (username text, best integer, pfp text, badges jsonb) language sql stable security definer set search_path = '' as $$
  select x.username, x.best, x.pfp, x.badges from (
    select split_part(u.email, '@', 1) as username,
           case when stat = 'level' then floor(sqrt(public.vw_xp(v.data) / 4000))::int + 1
                when stat = 'wishcoins' then least(2000000000, coalesce((public.vw_mg(v.data)->>'coins')::numeric, 0))::int
                else public.vw_any_score(v.data, stat) end as best,
           public.vw_xp(v.data) as tie, public.vw_pfp(v.data) as pfp, public.vw_badges(u.id) as badges
    from public.valowish_data v join auth.users u on u.id = v.user_id
    where stat in ('wishcoins', 'level', 'rank', 'worth', 'peak', 'cards', 'unique', 'cardworth')
      and u.email like '%@users.valowish.app'
      and (stat not in ('wishcoins', 'level') or (public.vw_xp(v.data) > 0 and not coalesce((public.vw_cb(v.data)->>'private')::boolean, false)))
      and u.id <> all ((select public.vw_hidden_ids())::uuid[])
  ) x
  where stat in ('wishcoins', 'level') or x.best > 0
  order by x.best desc, case when stat in ('wishcoins', 'level') then x.tie else 0 end desc, x.username
  limit 100;
$$;
revoke all on function public.vw_top_stat(text) from public;
grant execute on function public.vw_top_stat(text) to anon, authenticated;

create or replace function public.vw_collector_ranks(uname text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('board', b.board, 'rank', r.rnk, 'best', r.best, 'total', r.total) order by r.rnk), '[]'::jsonb)
  from (select unnest(array['wishcoins', 'level', 'rank', 'peak', 'worth', 'cards', 'unique', 'cardworth']) as board) b
  cross join lateral (select * from public.vw_board_all(b.board) a where a.username = lower(trim(uname))) r
  where not exists (select 1 from auth.users u join public.valowish_data v on v.user_id = u.id where u.email = lower(trim(uname)) || '@users.valowish.app'
    and u.id is distinct from auth.uid() and (not public.vw_share_on(v.data) or (public.vw_layout(v.data)->'tabsOff') ? 'rankings' or u.id = any (public.vw_hidden_ids())));
$$;
revoke all on function public.vw_collector_ranks(text) from public;
grant execute on function public.vw_collector_ranks(text) to anon, authenticated;

-- The VALORANT play streak, with the other card stats.
do $do$
declare src text := pg_get_functiondef((select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'vw_cards_of'));
begin
  if position('playStreak' in src) = 0 then
    src := replace(src, '''games'', public.vw_mg(d)->''games'',', '''playStreak'', public.vw_cb(d)->''playStreak'', ''games'', public.vw_mg(d)->''games'',');
    src := replace(src, 'array[''games'', ''counts'', ''streak'', ''checkIn'', ''packs'']', 'array[''games'', ''counts'', ''streak'', ''playStreak'', ''checkIn'', ''packs'']');
    if src !~ 'playStreak' then raise exception 'vw_cards_of isn''t the version this expects'; end if;
    execute src;
  end if;
end;
$do$;

-- ---------------------------------------------------------------- online
-- One small row for each player: their status and what they play right now.
create table if not exists public.vw_status (
  user_id uuid primary key references auth.users(id) on delete cascade,
  s text not null default 'online' check (s in ('online', 'idle', 'dnd', 'offline')),
  act jsonb not null default '{}'::jsonb check (octet_length(act::text) <= 1000),
  at timestamptz not null default now()
);
alter table public.vw_status enable row level security;
revoke all on public.vw_status from anon, authenticated;

-- Says you are here and answers how your friends are: one call for both.
create or replace function public.vw_status_beat(s text, act jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me uuid := auth.uid(); st text := vw_status_beat.s; a jsonb := coalesce(vw_status_beat.act, '{}'::jsonb);
begin
  if me is null then return '{}'::jsonb; end if;
  if st in ('online', 'idle', 'dnd', 'offline') then
    if jsonb_typeof(a) <> 'object' or octet_length(a::text) > 1000 then a := '{}'::jsonb; end if;
    insert into public.vw_status as x (user_id, s, act, at) values (me, st, case when st = 'offline' then '{}'::jsonb else a end, now())
    on conflict (user_id) do update set s = excluded.s, act = excluded.act, at = now();
  end if;
  return coalesce((
    select jsonb_object_agg(public.vw_uname(f.id), jsonb_build_object('s', x.s, 'act', x.act)) from (
      select case when r.from_id = me then r.to_id else r.from_id end as id from public.vw_friend_requests r where r.accepted and (r.from_id = me or r.to_id = me)) f
    join public.vw_status x on x.user_id = f.id
    where x.s <> 'offline' and x.at > now() - interval '150 seconds' and not public.vw_is_blocked(me, f.id) and not public.vw_is_blocked(f.id, me)), '{}'::jsonb);
end;
$$;
revoke all on function public.vw_status_beat(text, jsonb) from public, anon;
grant execute on function public.vw_status_beat(text, jsonb) to authenticated;

-- Ask a friend to let you into their party ('mp': VALOWISH, 'val': VALORANT).
create or replace function public.vw_join_ask(to_name text, kind text)
returns text language plpgsql security definer set search_path = '' as $$
declare t uuid; me text;
begin
  if auth.uid() is null then return 'login'; end if;
  if kind not in ('mp', 'val') then return 'bad'; end if;
  select id into t from auth.users where email = lower(trim(to_name)) || '@users.valowish.app';
  if t is null then return 'missing'; end if;
  if not exists (select 1 from public.vw_friend_requests r where r.accepted and ((r.from_id = t and r.to_id = auth.uid()) or (r.to_id = t and r.from_id = auth.uid()))) then return 'friends'; end if;
  if public.vw_is_blocked(auth.uid(), t) or public.vw_is_blocked(t, auth.uid()) then return 'friends'; end if;
  me := public.vw_uname(auth.uid());
  delete from public.vw_inbox where user_id = t and info->>'t' = 'ask' and info->>'from' = me;
  insert into public.vw_inbox (user_id, note, info) values (t, left('@' || me || ' asks to join your party', 120), jsonb_build_object('t', 'ask', 'from', me, 'kind', kind));
  return 'sent';
end;
$$;
revoke all on function public.vw_join_ask(text, text) from public, anon;
grant execute on function public.vw_join_ask(text, text) to authenticated;

create or replace function public.vw_join_answer(to_name text, kind text, code text)
returns text language plpgsql security definer set search_path = '' as $$
declare t uuid; me text; yes boolean := coalesce(code, '') <> '';
begin
  if auth.uid() is null then return 'login'; end if;
  if kind not in ('mp', 'val') or (yes and code !~ '^[A-Za-z0-9-]{3,16}$') then return 'bad'; end if;
  select id into t from auth.users where email = lower(trim(to_name)) || '@users.valowish.app';
  if t is null or public.vw_is_blocked(t, auth.uid()) then return 'missing'; end if;
  if not exists (select 1 from public.vw_friend_requests r where r.accepted and ((r.from_id = t and r.to_id = auth.uid()) or (r.to_id = t and r.from_id = auth.uid()))) then return 'friends'; end if;
  me := public.vw_uname(auth.uid());
  delete from public.vw_inbox where user_id = t and info->>'t' in ('ask_yes', 'ask_no') and info->>'from' = me;
  insert into public.vw_inbox (user_id, note, info) values (t, left('@' || me || case when yes then ' let you into their party' else ' can''t take you right now' end, 120),
    jsonb_strip_nulls(jsonb_build_object('t', case when yes then 'ask_yes' else 'ask_no' end, 'from', me, 'kind', kind, 'code', nullif(code, ''))));
  return 'sent';
end;
$$;
revoke all on function public.vw_join_answer(text, text, text) from public, anon;
grant execute on function public.vw_join_answer(text, text, text) to authenticated;

select 'ok' as v43, public.vw_shop_stock() as stock,
  (select count(*) from public.vw_top_stat('peak')) as peak, (select count(*) from public.vw_top_stat('cards')) as cards,
  (select count(*) from public.vw_top_stat('unique')) as uniq, (select count(*) from public.vw_top_stat('level')) as levels;
