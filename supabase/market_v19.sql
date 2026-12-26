-- Minigames 17.0 (website v95): WishCoins in trades, gifts, no trade limit, and
-- the market deciding card values. Still small: only the last 20 sale prices
-- of each card are kept.

alter table public.vw_trades add column if not exists give_coins integer not null default 0 check (give_coins between 0 and 100000000);
alter table public.vw_trades add column if not exists want_coins integer not null default 0 check (want_coins between 0 and 100000000);

-- Card lists: up to 50 per side now.
create or replace function public.vw_cardlist(j jsonb)
returns boolean language sql immutable set search_path = '' as $$
  select jsonb_typeof(j) = 'array' and jsonb_array_length(j) between 0 and 50
     and not exists (select 1 from jsonb_array_elements(j) e where jsonb_typeof(e) <> 'string' or char_length(e #>> '{}') not between 3 and 120);
$$;

-- Trade offers with WishCoins on either side; as many as you like (100 waiting at most).
create or replace function public.vw_trade_offer2(to_name text, give jsonb, want jsonb, give_coins integer, want_coins integer)
returns uuid language plpgsql security definer set search_path = '' as $$
declare t uuid; r uuid;
begin
  if auth.uid() is null then raise exception 'Log in to trade'; end if;
  select id into t from auth.users where email = lower(trim(to_name)) || '@users.valowish.app';
  if t is null or t = auth.uid() then raise exception 'That collector wasn''t found'; end if;
  if not public.vw_cardlist(give) or not public.vw_cardlist(want) then raise exception 'Pick up to 50 cards on each side'; end if;
  if give_coins < 0 or want_coins < 0 or give_coins > 100000000 or want_coins > 100000000 then raise exception 'That amount of WishCoins isn''t possible'; end if;
  if jsonb_array_length(give) + jsonb_array_length(want) = 0 and give_coins + want_coins = 0 then raise exception 'Add cards or WishCoins to the trade'; end if;
  if (select count(*) from public.vw_trades where from_user = auth.uid()) >= 100 then raise exception 'You have 100 trade offers waiting already'; end if;
  insert into public.vw_trades (from_user, to_user, give, want, give_coins, want_coins) values (auth.uid(), t, give, want, give_coins, want_coins) returning id into r;
  return r;
end;
$$;
revoke all on function public.vw_trade_offer2(text, jsonb, jsonb, integer, integer) from public, anon;
grant execute on function public.vw_trade_offer2(text, jsonb, jsonb, integer, integer) to authenticated;

create or replace function public.vw_trade_list()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'from', public.vw_uname(from_user), 'to', public.vw_uname(to_user),
                                               'give', give, 'want', want, 'give_coins', give_coins, 'want_coins', want_coins,
                                               'at', created_at, 'incoming', to_user = auth.uid()) order by created_at desc), '[]'::jsonb)
  from public.vw_trades where from_user = auth.uid() or to_user = auth.uid();
$$;

-- Taking back your offer: your cards and WishCoins come back (returned here).
drop function if exists public.vw_trade_cancel(uuid);
create or replace function public.vw_trade_cancel(trade uuid)
returns jsonb language sql security definer set search_path = '' as $$
  with d as (delete from public.vw_trades where id = trade and from_user = auth.uid() returning give, give_coins)
  select jsonb_build_object('cards', give, 'coins', give_coins) from d;
$$;
revoke all on function public.vw_trade_cancel(uuid) from public, anon;
grant execute on function public.vw_trade_cancel(uuid) to authenticated;

create or replace function public.vw_trade_decline(trade uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare t public.vw_trades;
begin
  delete from public.vw_trades where id = trade and to_user = auth.uid() returning * into t;
  if t.id is null then return false; end if;
  insert into public.vw_inbox (user_id, cards, coins, note) values (t.from_user, t.give, t.give_coins, left('@' || public.vw_uname(auth.uid()) || ' said no to your trade', 120));
  return true;
end;
$$;

-- Accepting: what you give (cards and WishCoins, taken out by the app) goes to
-- who offered; you get their cards and WishCoins (returned here).
drop function if exists public.vw_trade_accept(uuid);
create or replace function public.vw_trade_accept(trade uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.vw_trades;
begin
  delete from public.vw_trades where id = trade and to_user = auth.uid() returning * into t;
  if t.id is null then raise exception 'This trade isn''t there anymore'; end if;
  insert into public.vw_inbox (user_id, cards, coins, note) values (t.from_user, t.want, t.want_coins, left('@' || public.vw_uname(auth.uid()) || ' accepted your trade', 120));
  return jsonb_build_object('cards', t.give, 'coins', t.give_coins);
end;
$$;
revoke all on function public.vw_trade_accept(uuid) from public, anon;
grant execute on function public.vw_trade_accept(uuid) to authenticated;

-- Gifts: WishCoins and cards straight to another collector.
create or replace function public.vw_gift(to_name text, coins integer, cards jsonb, note text default '')
returns boolean language plpgsql security definer set search_path = '' as $$
declare t uuid;
begin
  if auth.uid() is null then raise exception 'Log in to send gifts'; end if;
  select id into t from auth.users where email = lower(trim(to_name)) || '@users.valowish.app';
  if t is null or t = auth.uid() then raise exception 'That collector wasn''t found'; end if;
  if coins < 0 or coins > 100000000 or not public.vw_cardlist(cards) or (coins = 0 and jsonb_array_length(cards) = 0) then raise exception 'Send WishCoins or up to 50 cards'; end if;
  if (select count(*) from public.vw_inbox where user_id = t) >= 500 then raise exception '@% has too many deliveries waiting; try later', to_name; end if;
  insert into public.vw_inbox (user_id, coins, cards, note)
  values (t, coins, cards, left('Gift from @' || public.vw_uname(auth.uid()) || case when coalesce(note, '') = '' then '' else ': ' || note end, 120));
  return true;
end;
$$;
revoke all on function public.vw_gift(text, integer, jsonb, text) from public, anon;
grant execute on function public.vw_gift(text, integer, jsonb, text) to authenticated;

-- Market values: the last 20 sale prices of each card.
create table if not exists public.vw_market_sales (
  id bigint generated always as identity primary key,
  card text not null,
  price integer not null,
  at timestamptz not null default now()
);
create index if not exists vw_market_sales_card on public.vw_market_sales (card, at desc);
alter table public.vw_market_sales enable row level security;
revoke all on public.vw_market_sales from anon, authenticated;

create or replace function public.vw_market_buy(listing uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare m public.vw_market;
begin
  if auth.uid() is null then raise exception 'Log in to buy from other players'; end if;
  delete from public.vw_market where id = listing and seller <> auth.uid() returning * into m;
  if m.id is null then raise exception 'Someone else bought it first, or it was taken off the market'; end if;
  insert into public.vw_inbox (user_id, coins, note) values (m.seller, m.price, left('Sold ' || coalesce(nullif(m.name, ''), 'a card') || ' to @' || public.vw_uname(auth.uid()), 120));
  insert into public.vw_market_sales (card, price) values (m.card, m.price);
  delete from public.vw_market_sales where card = m.card and id not in (select id from public.vw_market_sales where card = m.card order by at desc limit 20);
  return jsonb_build_object('card', m.card, 'price', m.price, 'seller', public.vw_uname(m.seller));
end;
$$;

-- What the market says cards are worth: the median of their last sales
-- (cards never sold aren't in the answer).
create or replace function public.vw_market_values(cards text[])
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_object_agg(card, v), '{}'::jsonb) from (
    select card, (percentile_cont(0.5) within group (order by price))::int as v, count(*) as n
    from public.vw_market_sales where card = any(cards[1:500]) group by card
  ) s;
$$;
revoke all on function public.vw_market_values(text[]) from public;
grant execute on function public.vw_market_values(text[]) to anon, authenticated;
