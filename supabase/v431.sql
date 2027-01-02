-- VALOWISH 43.1 (website v158): print numbers on cards, and Limited Tokens in gifts.
--
-- Every copy of a card that is made gets the next number of that card ("#3 of
-- 48") and keeps it when it is sold, traded or given. One small row per card
-- that was ever made; who has which number is in each player's own data. Cards
-- on their way between players carry their number as "card#3"; the server takes
-- it apart, so older app versions keep seeing plain card ids.

create table if not exists public.vw_prints (
  card text primary key check (char_length(card) between 3 and 120),
  n integer not null default 0
);
alter table public.vw_prints enable row level security;
revoke all on public.vw_prints from anon, authenticated;

-- The numbers of the cards people had before 43.1, handed over once.
create table if not exists public.vw_print_claims (
  user_id uuid primary key references auth.users(id) on delete cascade,
  prints jsonb not null
);
alter table public.vw_print_claims enable row level security;
revoke all on public.vw_print_claims from anon, authenticated;

alter table public.vw_market add column if not exists print integer;

create or replace function public.vw_untag(j jsonb)
returns jsonb language sql immutable set search_path = '' as $$
  select case when jsonb_typeof(j) = 'array' then coalesce((select jsonb_agg(regexp_replace(e.x, '#[0-9]{1,9}$', '') order by e.o) from jsonb_array_elements_text(j) with ordinality e(x, o)), '[]'::jsonb) else '[]'::jsonb end;
$$;

-- {"card": [3, 17]} of the cards that carry a number.
create or replace function public.vw_tags(j jsonb)
returns jsonb language sql immutable set search_path = '' as $$
  select case when jsonb_typeof(j) = 'array' then coalesce((
    select jsonb_object_agg(c, ns) from (
      select regexp_replace(e.x, '#[0-9]{1,9}$', '') as c, jsonb_agg(substring(e.x from '#([0-9]{1,9})$')::int) as ns
      from jsonb_array_elements_text(j) e(x) where e.x ~ '#[0-9]{1,9}$' group by 1) t), '{}'::jsonb) else '{}'::jsonb end;
$$;
revoke all on function public.vw_untag(jsonb), public.vw_tags(jsonb) from public, anon;

-- New copies: {"card": how many} in, {"card": how many were ever made} out. The
-- new ones are the last numbers.
create or replace function public.vw_print_take(cards jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r jsonb;
begin
  if auth.uid() is null then raise exception 'Log in first'; end if;
  if jsonb_typeof(cards) <> 'object' or (select count(*) from jsonb_object_keys(cards)) > 300 then raise exception 'Too many cards at once'; end if;
  with want as (
    select e.key as card, least(200, greatest(1, (e.value #>> '{}')::int)) as k
    from jsonb_each(cards) e where char_length(e.key) between 3 and 120 and jsonb_typeof(e.value) = 'number' and e.key !~ '#[0-9]+$' order by e.key),
  up as (
    insert into public.vw_prints as p (card, n) select card, k from want
    on conflict (card) do update set n = p.n + excluded.n returning p.card, p.n)
  select jsonb_object_agg(card, n) into r from up;
  return coalesce(r, '{}'::jsonb);
end;
$$;

-- How many copies of these cards were ever made.
create or replace function public.vw_print_totals(ids text[])
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_object_agg(card, n), '{}'::jsonb) from public.vw_prints where auth.uid() is not null and card = any (ids[1:300]);
$$;

create or replace function public.vw_print_claim()
returns jsonb language sql security definer set search_path = '' as $$
  delete from public.vw_print_claims where user_id = auth.uid() returning prints;
$$;
revoke all on function public.vw_print_take(jsonb), public.vw_print_totals(text[]), public.vw_print_claim() from public, anon;
grant execute on function public.vw_print_take(jsonb), public.vw_print_totals(text[]), public.vw_print_claim() to authenticated;

-- ---------------------------------------------------------------- the market

create or replace function public.vw_market_list(card text, name text, price integer)
returns uuid language plpgsql security definer set search_path = '' as $$
declare r uuid; cap integer := public.vw_market_cap_of(auth.uid());
begin
  if auth.uid() is null then raise exception 'Log in to sell to other players'; end if;
  if (select count(*) from public.vw_market where seller = auth.uid()) >= cap then raise exception 'You can have % cards on the market at once', cap; end if;
  insert into public.vw_market (seller, card, name, price, print)
  values (auth.uid(), regexp_replace(vw_market_list.card, '#[0-9]{1,9}$', ''), left(coalesce(vw_market_list.name, ''), 80), vw_market_list.price, substring(vw_market_list.card from '#([0-9]{1,9})$')::int) returning id into r;
  return r;
end;
$$;

create or replace function public.vw_market_list_many(items jsonb)
returns integer language plpgsql security definer set search_path = '' as $$
declare n integer; cap integer := public.vw_market_cap_of(auth.uid());
begin
  if auth.uid() is null then raise exception 'Log in to sell to other players'; end if;
  if jsonb_typeof(items) <> 'array' or jsonb_array_length(items) not between 1 and 50 then raise exception 'List 1 to 50 cards at a time'; end if;
  if (select count(*) from public.vw_market where seller = auth.uid()) + jsonb_array_length(items) > cap then raise exception 'You can have % cards on the market at once', cap; end if;
  insert into public.vw_market (seller, card, name, price, print)
  select auth.uid(), regexp_replace(x->>'card', '#[0-9]{1,9}$', ''), left(coalesce(x->>'name', ''), 80), (x->>'price')::int, substring(x->>'card' from '#([0-9]{1,9})$')::int
  from jsonb_array_elements(items) x
  where char_length(coalesce(x->>'card', '')) between 3 and 120 and (x->>'price')::int between 1 and 100000000;
  get diagnostics n = row_count;
  return n;
end;
$$;

create or replace function public.vw_market_cancel2(listing uuid)
returns jsonb language sql security definer set search_path = '' as $$
  delete from public.vw_market where id = listing and seller = auth.uid() returning jsonb_strip_nulls(jsonb_build_object('card', card, 'print', print));
$$;
revoke all on function public.vw_market_cancel2(uuid) from public, anon;
grant execute on function public.vw_market_cancel2(uuid) to authenticated;

CREATE OR REPLACE FUNCTION public.vw_market_buy(listing uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare m public.vw_market; got integer; again boolean; /* vw_fee */ w date := date_trunc('week', now())::date;
begin
  if auth.uid() is null then raise exception 'Log in to buy from other players'; end if;
  delete from public.vw_market where id = listing and seller <> auth.uid() returning * into m;
  if m.id is null then raise exception 'Someone else bought it first, or it was taken off the market'; end if;
  got := m.price - ceil(m.price * 0.05)::int;
  again := exists (select 1 from public.vw_market_history h where h.card = m.card and h.at > now() - interval '30 days'
    and ((h.buyer = auth.uid() and h.seller = m.seller) or (h.buyer = m.seller and h.seller = auth.uid())));
  insert into public.vw_inbox (user_id, coins, note, info) values (m.seller, got, left('Sold ' || coalesce(nullif(m.name, ''), 'a card') || ' to @' || public.vw_uname(auth.uid()), 120),
    jsonb_build_object('t', 'sold', 'card', m.card, 'name', m.name, 'price', got, 'from', public.vw_uname(auth.uid())));
  if not again then insert into public.vw_market_sales (card, price) values (m.card, m.price); end if;
  delete from public.vw_market_sales where card = m.card and id not in (select id from public.vw_market_sales where card = m.card order by at desc limit 20);
  insert into public.vw_market_people (user_id, sold, earned, wk, sold_w, earned_w) values (m.seller, 1, got, w, 1, got)
  on conflict (user_id) do update set
    sold = public.vw_market_people.sold + 1,
    earned = public.vw_market_people.earned + got,
    sold_w = case when public.vw_market_people.wk = w then public.vw_market_people.sold_w + 1 else 1 end,
    earned_w = case when public.vw_market_people.wk = w then public.vw_market_people.earned_w + got else got end,
    wk = w;
  insert into public.vw_market_people (user_id, bought, spent) values (auth.uid(), 1, m.price)
  on conflict (user_id) do update set bought = public.vw_market_people.bought + 1, spent = public.vw_market_people.spent + m.price;
  delete from public.vw_market_history where at < now() - interval '30 days';
  insert into public.vw_market_history (buyer, seller, card, name, price) values (auth.uid(), m.seller, m.card, coalesce(m.name, ''), m.price);
  if (select count(*) from public.vw_market_live) >= 20 then delete from public.vw_market_live; end if;
  insert into public.vw_market_live (buyer, seller, card, name, price) values (auth.uid(), m.seller, m.card, coalesce(m.name, ''), m.price);
  return jsonb_build_object('card', m.card, 'print', m.print, 'price', m.price, 'seller', public.vw_uname(m.seller));
end;
$$;

CREATE OR REPLACE FUNCTION public.vw_admin_unlist(listing uuid, why text DEFAULT ''::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare m public.vw_market; me text := public.vw_uname(auth.uid()); msg text;
begin
  perform public.vw_admin_check();
  delete from public.vw_market where id = listing returning * into m;
  if m.id is null then raise exception 'That listing is gone already'; end if;
  msg := 'Your listing was taken down, here is your card back.' || case when trim(coalesce(why, '')) = '' then '' else ' ' || left(trim(why), 120) end;
  insert into public.vw_inbox (user_id, coins, cards, note, info) values (m.seller, 0, jsonb_build_array(m.card), left('Gift from @' || me || ': ' || msg, 120),
    jsonb_build_object('t', 'gift', 'from', me, 'tokens', '{}'::jsonb, 'msg', msg, 'prints', case when m.print is null then '{}'::jsonb else jsonb_build_object(m.card, jsonb_build_array(m.print)) end));
  perform public.vw_admin_note('Took down ' || m.name || ' by @' || public.vw_uname(m.seller));
  return true;
end;
$$;

-- ---------------------------------------------------------------- trades and gifts

alter table public.vw_trades add column if not exists prints jsonb not null default '{}'::jsonb;

CREATE OR REPLACE FUNCTION public.vw_trade_offer2(to_name text, give jsonb, want jsonb, give_coins integer, want_coins integer)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare t uuid; r uuid;
begin
  if auth.uid() is null then raise exception 'Log in to trade'; end if;
  select id into t from auth.users where email = lower(trim(to_name)) || '@users.valowish.app';
  if t is null or t = auth.uid() then raise exception 'That collector wasn''t found'; end if;
  if not public.vw_cardlist(give) or not public.vw_cardlist(want) then raise exception 'Pick up to 50 cards on each side'; end if;
  if give_coins < 0 or want_coins < 0 or give_coins > 100000000 or want_coins > 100000000 then raise exception 'That amount of WishCoins isn''t possible'; end if;
  if jsonb_array_length(give) + jsonb_array_length(want) = 0 and give_coins + want_coins = 0 then raise exception 'Add cards or WishCoins to the trade'; end if;
  if (select count(*) from public.vw_trades where from_user = auth.uid()) >= 100 then raise exception 'You have 100 trade offers waiting already'; end if;
  insert into public.vw_trades (from_user, to_user, give, want, give_coins, want_coins, prints) values (auth.uid(), t, public.vw_untag(give), public.vw_untag(want), give_coins, want_coins, public.vw_tags(give)) returning id into r;
  return r;
end;
$$;

CREATE OR REPLACE FUNCTION public.vw_trade_accept(trade uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare t public.vw_trades;
begin
  delete from public.vw_trades where id = trade and to_user = auth.uid() returning * into t;
  if t.id is null then raise exception 'This trade isn''t there anymore'; end if;
  insert into public.vw_inbox (user_id, cards, coins, note, info) values (t.from_user, t.want, t.want_coins, left('@' || public.vw_uname(auth.uid()) || ' accepted your trade', 120),
    jsonb_build_object('t', 'trade_yes', 'from', public.vw_uname(auth.uid()), 'gave', case when octet_length(t.give::text) <= 6000 then t.give else '[]'::jsonb end, 'gaveCoins', t.give_coins));
  return jsonb_build_object('cards', t.give, 'coins', t.give_coins, 'prints', t.prints);
end;
$$;

-- The same, with the numbers of the cards that are given back.
CREATE OR REPLACE FUNCTION public.vw_trade_accept2(trade uuid, given jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare t public.vw_trades;
begin
  delete from public.vw_trades where id = trade and to_user = auth.uid() returning * into t;
  if t.id is null then raise exception 'This trade isn''t there anymore'; end if;
  insert into public.vw_inbox (user_id, cards, coins, note, info) values (t.from_user, t.want, t.want_coins, left('@' || public.vw_uname(auth.uid()) || ' accepted your trade', 120),
    jsonb_build_object('t', 'trade_yes', 'from', public.vw_uname(auth.uid()), 'gave', case when octet_length(t.give::text) <= 6000 then t.give else '[]'::jsonb end, 'gaveCoins', t.give_coins,
      'prints', case when public.vw_cardlist(given) and (select coalesce(jsonb_agg(x order by x), '[]'::jsonb) from jsonb_array_elements_text(public.vw_untag(given)) x) = (select coalesce(jsonb_agg(x order by x), '[]'::jsonb) from jsonb_array_elements_text(t.want) x) then public.vw_tags(given) else '{}'::jsonb end));
  return jsonb_build_object('cards', t.give, 'coins', t.give_coins, 'prints', t.prints);
end;
$$;
revoke all on function public.vw_trade_accept2(uuid, jsonb) from public, anon;
grant execute on function public.vw_trade_accept2(uuid, jsonb) to authenticated;

CREATE OR REPLACE FUNCTION public.vw_trade_cancel(trade uuid)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
  with d as (delete from public.vw_trades where id = trade and from_user = auth.uid() returning give, give_coins, prints)
  select jsonb_build_object('cards', give, 'coins', give_coins, 'prints', prints) from d;
$$;

CREATE OR REPLACE FUNCTION public.vw_trade_decline(trade uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare t public.vw_trades;
begin
  delete from public.vw_trades where id = trade and to_user = auth.uid() returning * into t;
  if t.id is null then return false; end if;
  insert into public.vw_inbox (user_id, cards, coins, note, info) values (t.from_user, t.give, t.give_coins, left('@' || public.vw_uname(auth.uid()) || ' said no to your trade', 120),
    jsonb_build_object('t', 'trade_no', 'from', public.vw_uname(auth.uid()), 'prints', t.prints));
  return true;
end;
$$;

CREATE OR REPLACE FUNCTION public.vw_gift2(to_name text, coins integer, cards jsonb, note text DEFAULT ''::text, tokens jsonb DEFAULT '{}'::jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare t uuid; k text; n integer; list text := ''; toks jsonb := '{}'::jsonb;
begin
  if auth.uid() is null then raise exception 'Log in to send gifts'; end if;
  select id into t from auth.users where email = lower(trim(to_name)) || '@users.valowish.app';
  if t is null or t = auth.uid() then raise exception 'That collector wasn''t found'; end if;
  if coalesce(jsonb_typeof(tokens), '') <> 'object' then raise exception 'That gift isn''t valid'; end if;
  foreach k in array array['luck', 'pirate', 'rare', 'free', 'keys', 'tickets', 'limited'] loop
    if tokens ? k then
      if coalesce(tokens->>k, '') !~ '^[0-9]{1,3}$' then raise exception 'Up to 999 of each token at once'; end if;
      n := (tokens->>k)::integer;
      if n > 0 then
        list := list || case when list = '' then '' else ',' end || k || ':' || n;
        toks := toks || jsonb_build_object(k, n);
      end if;
    end if;
  end loop;
  if coins < 0 or coins > 100000000 or not public.vw_cardlist(cards) or (coins = 0 and jsonb_array_length(cards) = 0 and list = '') then
    raise exception 'Send WishCoins, tokens or up to 50 cards';
  end if;
  if (select count(*) from public.vw_inbox where user_id = t) >= 500 then raise exception '@% has too many deliveries waiting; try later', to_name; end if;
  insert into public.vw_inbox (user_id, coins, cards, note, info)
  values (t, coins, public.vw_untag(cards), left('Gift from @' || public.vw_uname(auth.uid()) || case when list = '' then '' else ' [tokens ' || list || ']' end
    || case when coalesce(note, '') = '' then '' else ': ' || left(note, 60) end, 120),
    jsonb_build_object('t', 'gift', 'from', public.vw_uname(auth.uid()), 'tokens', toks, 'msg', left(coalesce(note, ''), 200), 'prints', public.vw_tags(cards)));
  return true;
end;
$$;

CREATE OR REPLACE FUNCTION public.vw_gift(to_name text, coins integer, cards jsonb, note text DEFAULT ''::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare t uuid;
begin
  if auth.uid() is null then raise exception 'Log in to send gifts'; end if;
  select id into t from auth.users where email = lower(trim(to_name)) || '@users.valowish.app';
  if t is null or t = auth.uid() then raise exception 'That collector wasn''t found'; end if;
  if coins < 0 or coins > 100000000 or not public.vw_cardlist(cards) or (coins = 0 and jsonb_array_length(cards) = 0) then raise exception 'Send WishCoins or up to 50 cards'; end if;
  if (select count(*) from public.vw_inbox where user_id = t) >= 500 then raise exception '@% has too many deliveries waiting; try later', to_name; end if;
  insert into public.vw_inbox (user_id, coins, cards, note, info)
  values (t, coins, public.vw_untag(cards), left('Gift from @' || public.vw_uname(auth.uid()) || case when coalesce(note, '') = '' then '' else ': ' || note end, 120), jsonb_build_object('t', 'gift', 'from', public.vw_uname(auth.uid()), 'msg', left(coalesce(note, ''), 200), 'prints', public.vw_tags(cards)));
  return true;
end;
$$;

-- ---------------------------------------------------------------- cards from before 43.1

-- Numbered by the date each player got the card. Runs once: only while nothing
-- was numbered yet.
do $$
begin
  if exists (select 1 from public.vw_prints) then return; end if;
  create temporary table t_have on commit drop as
  select d.user_id, e.key as card, least(500, (e.value #>> '{}')::numeric::int) as k, nullif(d.data #>> array['cardBook', 'got', e.key], '') as got
  from public.valowish_data d, jsonb_each(case when jsonb_typeof(d.data #> '{cardBook,cards}') = 'object' then d.data #> '{cardBook,cards}' else '{}'::jsonb end) e
  where jsonb_typeof(e.value) = 'number' and (e.value #>> '{}')::numeric >= 1 and char_length(e.key) between 3 and 120;
  create temporary table t_num on commit drop as
  select user_id, card, k, sum(k) over (partition by card order by got nulls last, user_id) as upto from t_have;
  insert into public.vw_print_claims (user_id, prints)
  select user_id, jsonb_object_agg(card, (select jsonb_agg(g order by g) from generate_series(upto - k + 1, upto) g)) from t_num group by user_id;
  insert into public.vw_prints (card, n) select card, max(upto) from t_num group by card;
  -- Then the cards on the market, oldest first.
  with m as (select id, card, row_number() over (partition by card order by created_at, id) as r from public.vw_market where print is null),
  b as (select m.id, m.card, m.r + coalesce(p.n, 0) as num from m left join public.vw_prints p on p.card = m.card),
  u as (update public.vw_market x set print = b.num from b where x.id = b.id returning b.card, b.num)
  insert into public.vw_prints (card, n) select card, max(num) from u group by card on conflict (card) do update set n = excluded.n;
end $$;

select jsonb_build_object('ok', true, 'cards', (select count(*) from public.vw_prints), 'copies', (select coalesce(sum(n), 0) from public.vw_prints), 'players', (select count(*) from public.vw_print_claims), 'listed', (select count(*) from public.vw_market where print is not null)) as v431;
