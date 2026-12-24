-- Minigames trading (website v91 / app 15.0): player market, trades, the
-- limited drop and deliveries. Kept small on purpose: only active listings,
-- pending trades, undelivered items and the last 2 days of the drop are stored.
-- WishCoins and cards live in each player's own data; these tables only carry
-- what moves between players.

create table if not exists public.vw_market (
  id uuid primary key default gen_random_uuid(),
  seller uuid not null references auth.users(id) on delete cascade,
  card text not null check (char_length(card) between 3 and 120),
  name text not null default '' check (char_length(name) <= 80),
  price integer not null check (price between 1 and 1000000),
  created_at timestamptz not null default now()
);
create index if not exists vw_market_seller on public.vw_market (seller);
alter table public.vw_market enable row level security;
revoke all on public.vw_market from anon, authenticated;

create table if not exists public.vw_inbox (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  coins integer not null default 0,
  cards jsonb not null default '[]'::jsonb,
  note text not null default '' check (char_length(note) <= 120),
  created_at timestamptz not null default now()
);
create index if not exists vw_inbox_user on public.vw_inbox (user_id);
alter table public.vw_inbox enable row level security;
revoke all on public.vw_inbox from anon, authenticated;

create table if not exists public.vw_trades (
  id uuid primary key default gen_random_uuid(),
  from_user uuid not null references auth.users(id) on delete cascade,
  to_user uuid not null references auth.users(id) on delete cascade,
  give jsonb not null default '[]'::jsonb,
  want jsonb not null default '[]'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists vw_trades_to on public.vw_trades (to_user);
create index if not exists vw_trades_from on public.vw_trades (from_user);
alter table public.vw_trades enable row level security;
revoke all on public.vw_trades from anon, authenticated;

create table if not exists public.vw_drop (
  day date primary key,
  sold jsonb not null default '{}'::jsonb
);
alter table public.vw_drop enable row level security;
revoke all on public.vw_drop from anon, authenticated;

create or replace function public.vw_uname(u uuid)
returns text language sql stable security definer set search_path = '' as $$
  select case when email like '%@users.valowish.app' then split_part(email, '@', 1) else 'player' end from auth.users where id = u;
$$;
revoke all on function public.vw_uname(uuid) from public, anon, authenticated;

-- A card list from the app: 1 to 10 card ids.
create or replace function public.vw_cardlist(j jsonb)
returns boolean language sql immutable set search_path = '' as $$
  select jsonb_typeof(j) = 'array' and jsonb_array_length(j) between 0 and 10
     and not exists (select 1 from jsonb_array_elements(j) e where jsonb_typeof(e) <> 'string' or char_length(e #>> '{}') not between 3 and 120);
$$;
revoke all on function public.vw_cardlist(jsonb) from public, anon, authenticated;

-- ---------------------------------------------------------------- market

create or replace function public.vw_market_list(card text, name text, price integer)
returns uuid language plpgsql security definer set search_path = '' as $$
declare r uuid;
begin
  if auth.uid() is null then raise exception 'Log in to sell to other players'; end if;
  if (select count(*) from public.vw_market where seller = auth.uid()) >= 20 then raise exception 'You can have 20 cards on the market at once'; end if;
  insert into public.vw_market (seller, card, name, price) values (auth.uid(), vw_market_list.card, left(coalesce(vw_market_list.name, ''), 80), vw_market_list.price) returning id into r;
  return r;
end;
$$;
revoke all on function public.vw_market_list(text, text, integer) from public, anon;
grant execute on function public.vw_market_list(text, text, integer) to authenticated;

-- Takes your listing back; returns its card (the app puts it back in your collection).
create or replace function public.vw_market_cancel(listing uuid)
returns text language sql security definer set search_path = '' as $$
  delete from public.vw_market where id = listing and seller = auth.uid() returning card;
$$;
revoke all on function public.vw_market_cancel(uuid) from public, anon;
grant execute on function public.vw_market_cancel(uuid) to authenticated;

-- Search active listings by card name (and game: a card id prefix like 'tcg:pokemon').
create or replace function public.vw_market_search(q text, kind text default '')
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(x order by x->>'at' desc), '[]'::jsonb) from (
    select jsonb_build_object('id', m.id, 'card', m.card, 'name', m.name, 'price', m.price, 'at', m.created_at,
                              'seller', public.vw_uname(m.seller), 'mine', m.seller = auth.uid()) x
    from public.vw_market m
    where (coalesce(q, '') = '' or m.name ilike '%' || replace(replace(left(q, 40), '%', ''), '_', '\_') || '%')
      and (coalesce(kind, '') = '' or m.card like kind || '%')
    order by m.created_at desc
    limit 60
  ) s;
$$;
revoke all on function public.vw_market_search(text, text) from public;
grant execute on function public.vw_market_search(text, text) to anon, authenticated;

create or replace function public.vw_market_of(uname text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'card', m.card, 'name', m.name, 'price', m.price, 'at', m.created_at,
                                               'seller', split_part(u.email, '@', 1), 'mine', m.seller = auth.uid()) order by m.created_at desc), '[]'::jsonb)
  from public.vw_market m join auth.users u on u.id = m.seller
  where u.email = lower(trim(uname)) || '@users.valowish.app';
$$;
revoke all on function public.vw_market_of(text) from public;
grant execute on function public.vw_market_of(text) to anon, authenticated;

-- Buys a listing (first come, first served). The seller gets the WishCoins as a
-- delivery; the app takes the buyer's WishCoins and adds the card.
create or replace function public.vw_market_buy(listing uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare m public.vw_market;
begin
  if auth.uid() is null then raise exception 'Log in to buy from other players'; end if;
  delete from public.vw_market where id = listing and seller <> auth.uid() returning * into m;
  if m.id is null then raise exception 'Someone else bought it first, or it was taken off the market'; end if;
  insert into public.vw_inbox (user_id, coins, note) values (m.seller, m.price, left('Sold ' || coalesce(nullif(m.name, ''), 'a card') || ' to @' || public.vw_uname(auth.uid()), 120));
  return jsonb_build_object('card', m.card, 'price', m.price, 'seller', public.vw_uname(m.seller));
end;
$$;
revoke all on function public.vw_market_buy(uuid) from public, anon;
grant execute on function public.vw_market_buy(uuid) to authenticated;

-- ---------------------------------------------------------------- deliveries

-- Everything waiting for you; it's removed as it's handed over.
create or replace function public.vw_inbox_take()
returns jsonb language sql security definer set search_path = '' as $$
  with d as (delete from public.vw_inbox where user_id = auth.uid() returning coins, cards, note, created_at)
  select coalesce(jsonb_agg(jsonb_build_object('coins', coins, 'cards', cards, 'note', note, 'at', created_at) order by created_at), '[]'::jsonb) from d;
$$;
revoke all on function public.vw_inbox_take() from public, anon;
grant execute on function public.vw_inbox_take() to authenticated;

-- ---------------------------------------------------------------- trades

create or replace function public.vw_trade_offer(to_name text, give jsonb, want jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare t uuid; r uuid;
begin
  if auth.uid() is null then raise exception 'Log in to trade'; end if;
  select id into t from auth.users where email = lower(trim(to_name)) || '@users.valowish.app';
  if t is null or t = auth.uid() then raise exception 'That collector wasn''t found'; end if;
  if not public.vw_cardlist(give) or not public.vw_cardlist(want) or jsonb_array_length(give) + jsonb_array_length(want) = 0 then raise exception 'Pick up to 10 cards on each side'; end if;
  if (select count(*) from public.vw_trades where from_user = auth.uid()) >= 10 then raise exception 'You can have 10 trade offers waiting at once'; end if;
  insert into public.vw_trades (from_user, to_user, give, want) values (auth.uid(), t, give, want) returning id into r;
  return r;
end;
$$;
revoke all on function public.vw_trade_offer(text, jsonb, jsonb) from public, anon;
grant execute on function public.vw_trade_offer(text, jsonb, jsonb) to authenticated;

create or replace function public.vw_trade_list()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'from', public.vw_uname(from_user), 'to', public.vw_uname(to_user),
                                               'give', give, 'want', want, 'at', created_at, 'incoming', to_user = auth.uid()) order by created_at desc), '[]'::jsonb)
  from public.vw_trades where from_user = auth.uid() or to_user = auth.uid();
$$;
revoke all on function public.vw_trade_list() from public, anon;
grant execute on function public.vw_trade_list() to authenticated;

-- Taking back your own offer: returns your cards (the app puts them back).
create or replace function public.vw_trade_cancel(trade uuid)
returns jsonb language sql security definer set search_path = '' as $$
  delete from public.vw_trades where id = trade and from_user = auth.uid() returning give;
$$;
revoke all on function public.vw_trade_cancel(uuid) from public, anon;
grant execute on function public.vw_trade_cancel(uuid) to authenticated;

-- Saying no: the offered cards go back to who offered them.
create or replace function public.vw_trade_decline(trade uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare t public.vw_trades;
begin
  delete from public.vw_trades where id = trade and to_user = auth.uid() returning * into t;
  if t.id is null then return false; end if;
  insert into public.vw_inbox (user_id, cards, note) values (t.from_user, t.give, left('@' || public.vw_uname(auth.uid()) || ' said no to your trade', 120));
  return true;
end;
$$;
revoke all on function public.vw_trade_decline(uuid) from public, anon;
grant execute on function public.vw_trade_decline(uuid) to authenticated;

-- Accepting: the app has taken the wanted cards out of your collection; they go
-- to who offered, and you get their offered cards (returned here).
create or replace function public.vw_trade_accept(trade uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.vw_trades;
begin
  delete from public.vw_trades where id = trade and to_user = auth.uid() returning * into t;
  if t.id is null then raise exception 'This trade isn''t there anymore'; end if;
  insert into public.vw_inbox (user_id, cards, note) values (t.from_user, t.want, left('@' || public.vw_uname(auth.uid()) || ' accepted your trade', 120));
  return t.give;
end;
$$;
revoke all on function public.vw_trade_accept(uuid) from public, anon;
grant execute on function public.vw_trade_accept(uuid) to authenticated;

-- ---------------------------------------------------------------- limited drop

-- Who bought what today (the drop's cards and stock are the same for everyone).
create or replace function public.vw_drop_state(d date)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce((select jsonb_object_agg(k, jsonb_build_object('n', jsonb_array_length(v), 'me', v ? coalesce(auth.uid()::text, '-')))
                   from public.vw_drop, jsonb_each(sold) e(k, v) where day = d), '{}'::jsonb);
$$;
revoke all on function public.vw_drop_state(date) from public;
grant execute on function public.vw_drop_state(date) to anon, authenticated;

-- Buys one of a limited card: one per player, while stock lasts.
create or replace function public.vw_drop_buy(d date, card text, stock integer)
returns boolean language plpgsql security definer set search_path = '' as $$
declare cur jsonb;
begin
  if auth.uid() is null then raise exception 'Log in to buy from the limited drop'; end if;
  if d <> (now() at time zone 'utc')::date or stock not between 1 and 50 or char_length(card) not between 3 and 120 then raise exception 'This drop is over'; end if;
  delete from public.vw_drop where day < d - 1;
  insert into public.vw_drop (day) values (d) on conflict (day) do nothing;
  select coalesce(sold->card, '[]'::jsonb) into cur from public.vw_drop where day = d for update;
  if cur ? auth.uid()::text then raise exception 'You already got this one'; end if;
  if jsonb_array_length(cur) >= stock then raise exception 'Sold out'; end if;
  update public.vw_drop set sold = jsonb_set(sold, array[card], cur || to_jsonb(auth.uid()::text)) where day = d;
  return true;
end;
$$;
revoke all on function public.vw_drop_buy(date, text, integer) from public, anon;
grant execute on function public.vw_drop_buy(date, text, integer) to authenticated;
