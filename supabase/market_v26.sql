-- VALOWISH 26 market: more listing slots, top sellers and earners, trending
-- cards and deals, and the community economy. Two tiny tables (one row per
-- player who bought slots or sold/bought on the market); everything else is
-- read from what's already there.

-- ---------------------------------------------------------------- listing slots
create table if not exists public.vw_market_slots (
  user_id uuid primary key references auth.users(id) on delete cascade,
  extra integer not null default 0 check (extra between 0 and 100000)
);
alter table public.vw_market_slots enable row level security;
revoke all on public.vw_market_slots from anon, authenticated;

create or replace function public.vw_market_cap_of(u uuid)
returns integer language sql stable security definer set search_path = '' as $$
  select 100 + coalesce((select extra from public.vw_market_slots where user_id = u), 0);
$$;
revoke all on function public.vw_market_cap_of(uuid) from public, anon, authenticated;

create or replace function public.vw_market_cap()
returns integer language sql stable security definer set search_path = '' as $$
  select public.vw_market_cap_of(auth.uid());
$$;
revoke all on function public.vw_market_cap() from public, anon;
grant execute on function public.vw_market_cap() to authenticated;

-- The app takes the 10,000 WishCoins; this adds the 100 slots.
create or replace function public.vw_market_add_slots()
returns integer language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'Log in to buy more listing slots'; end if;
  insert into public.vw_market_slots (user_id, extra) values (auth.uid(), 100)
  on conflict (user_id) do update set extra = least(public.vw_market_slots.extra + 100, 100000);
  return public.vw_market_cap();
end;
$$;
revoke all on function public.vw_market_add_slots() from public, anon;
grant execute on function public.vw_market_add_slots() to authenticated;

create or replace function public.vw_market_list_many(items jsonb)
returns integer language plpgsql security definer set search_path = '' as $$
declare n integer; cap integer := public.vw_market_cap_of(auth.uid());
begin
  if auth.uid() is null then raise exception 'Log in to sell to other players'; end if;
  if jsonb_typeof(items) <> 'array' or jsonb_array_length(items) not between 1 and 50 then raise exception 'List 1 to 50 cards at a time'; end if;
  if (select count(*) from public.vw_market where seller = auth.uid()) + jsonb_array_length(items) > cap then raise exception 'You can have % cards on the market at once', cap; end if;
  insert into public.vw_market (seller, card, name, price)
  select auth.uid(), x->>'card', left(coalesce(x->>'name', ''), 80), (x->>'price')::int
  from jsonb_array_elements(items) x
  where char_length(coalesce(x->>'card', '')) between 3 and 120 and (x->>'price')::int between 1 and 1000000;
  get diagnostics n = row_count;
  return n;
end;
$$;

create or replace function public.vw_market_list(card text, name text, price integer)
returns uuid language plpgsql security definer set search_path = '' as $$
declare r uuid; cap integer := public.vw_market_cap_of(auth.uid());
begin
  if auth.uid() is null then raise exception 'Log in to sell to other players'; end if;
  if (select count(*) from public.vw_market where seller = auth.uid()) >= cap then raise exception 'You can have % cards on the market at once', cap; end if;
  insert into public.vw_market (seller, card, name, price) values (auth.uid(), vw_market_list.card, left(coalesce(vw_market_list.name, ''), 80), vw_market_list.price) returning id into r;
  return r;
end;
$$;

-- ---------------------------------------------------------------- sellers and earners
-- One row per player: cards sold and WishCoins earned (all time and this
-- week, Monday to Sunday UTC), cards bought and WishCoins spent.
create table if not exists public.vw_market_people (
  user_id uuid primary key references auth.users(id) on delete cascade,
  sold integer not null default 0,
  earned bigint not null default 0,
  bought integer not null default 0,
  spent bigint not null default 0,
  wk date not null default date_trunc('week', now())::date,
  sold_w integer not null default 0,
  earned_w bigint not null default 0
);
alter table public.vw_market_people enable row level security;
revoke all on public.vw_market_people from anon, authenticated;

create or replace function public.vw_market_buy(listing uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare m public.vw_market; w date := date_trunc('week', now())::date;
begin
  if auth.uid() is null then raise exception 'Log in to buy from other players'; end if;
  delete from public.vw_market where id = listing and seller <> auth.uid() returning * into m;
  if m.id is null then raise exception 'Someone else bought it first, or it was taken off the market'; end if;
  insert into public.vw_inbox (user_id, coins, note) values (m.seller, m.price, left('Sold ' || coalesce(nullif(m.name, ''), 'a card') || ' to @' || public.vw_uname(auth.uid()), 120));
  insert into public.vw_market_sales (card, price) values (m.card, m.price);
  delete from public.vw_market_sales where card = m.card and id not in (select id from public.vw_market_sales where card = m.card order by at desc limit 20);
  insert into public.vw_market_people (user_id, sold, earned, wk, sold_w, earned_w) values (m.seller, 1, m.price, w, 1, m.price)
  on conflict (user_id) do update set
    sold = public.vw_market_people.sold + 1,
    earned = public.vw_market_people.earned + m.price,
    sold_w = case when public.vw_market_people.wk = w then public.vw_market_people.sold_w + 1 else 1 end,
    earned_w = case when public.vw_market_people.wk = w then public.vw_market_people.earned_w + m.price else m.price end,
    wk = w;
  insert into public.vw_market_people (user_id, bought, spent) values (auth.uid(), 1, m.price)
  on conflict (user_id) do update set bought = public.vw_market_people.bought + 1, spent = public.vw_market_people.spent + m.price;
  return jsonb_build_object('card', m.card, 'price', m.price, 'seller', public.vw_uname(m.seller));
end;
$$;

-- by: 'sold' (top sellers) or 'earned' (top earners); period: 'week' or 'all'.
create or replace function public.vw_market_top(by text default 'sold', period text default 'week', lim integer default 20)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(x), '[]'::jsonb) from (
    select jsonb_build_object('u', public.vw_uname(p.user_id),
      'sold', case when period = 'week' then (case when p.wk = date_trunc('week', now())::date then p.sold_w else 0 end) else p.sold end,
      'earned', case when period = 'week' then (case when p.wk = date_trunc('week', now())::date then p.earned_w else 0 end) else p.earned end,
      'listings', (select count(*) from public.vw_market m where m.seller = p.user_id)) x
    from public.vw_market_people p
    where case when period = 'week' then p.wk = date_trunc('week', now())::date and p.sold_w > 0 else p.sold > 0 end
    order by
      case when by = 'earned' then (case when period = 'week' then p.earned_w else p.earned end) else (case when period = 'week' then p.sold_w else p.sold end) end desc,
      case when by = 'earned' then (case when period = 'week' then p.sold_w else p.sold end) else (case when period = 'week' then p.earned_w else p.earned end) end desc
    limit least(greatest(lim, 1), 50)
  ) s;
$$;
revoke all on function public.vw_market_top(text, text, integer) from public;
grant execute on function public.vw_market_top(text, text, integer) to anon, authenticated;

-- ---------------------------------------------------------------- discovery
-- Cards that sold the most in the last 7 days, with their median price.
create or replace function public.vw_market_trending(lim integer default 20)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(x), '[]'::jsonb) from (
    select jsonb_build_object('card', card, 'n', count(*), 'median', (percentile_cont(0.5) within group (order by price))::int,
      'listed', (select count(*) from public.vw_market m where m.card = s.card)) x
    from public.vw_market_sales s where at > now() - interval '7 days'
    group by card order by count(*) desc, max(at) desc
    limit least(greatest(lim, 1), 50)
  ) t;
$$;
revoke all on function public.vw_market_trending(integer) from public;
grant execute on function public.vw_market_trending(integer) to anon, authenticated;

-- Listings priced under what the card usually sells for (2+ sales).
create or replace function public.vw_market_deals(lim integer default 24)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(x order by off desc), '[]'::jsonb) from (
    select jsonb_build_object('id', m.id, 'card', m.card, 'name', m.name, 'price', m.price, 'at', m.created_at,
      'seller', public.vw_uname(m.seller), 'mine', m.seller = auth.uid(), 'value', v.median) x,
      (v.median - m.price)::float / greatest(v.median, 1) as off
    from public.vw_market m
    join (select card, (percentile_cont(0.5) within group (order by price))::int as median from public.vw_market_sales group by card having count(*) >= 2) v on v.card = m.card
    where m.price < v.median
    order by (v.median - m.price)::float / greatest(v.median, 1) desc
    limit least(greatest(lim, 1), 60)
  ) d;
$$;
revoke all on function public.vw_market_deals(integer) from public;
grant execute on function public.vw_market_deals(integer) to anon, authenticated;

-- ---------------------------------------------------------------- economy
-- The rarest cards in the community: fewest collectors own them (then
-- fewest copies). Read straight from everyone's collection, nothing copied.
create or replace function public.vw_economy(lim integer default 40)
returns jsonb language sql stable security definer set search_path = '' as $$
  with c as (
    select e.key as card, count(*) as owners, sum(case when jsonb_typeof(e.value) = 'number' then (e.value)::text::int else 1 end) as copies
    from public.valowish_data v,
         jsonb_each(case when jsonb_typeof(public.vw_cb(v.data)->'cards') = 'object' then public.vw_cb(v.data)->'cards' else '{}'::jsonb end) e
    group by e.key
  )
  select jsonb_build_object(
    'collectors', (select count(*) from public.valowish_data v where jsonb_typeof(public.vw_cb(v.data)->'cards') = 'object'),
    'distinct', (select count(*) from c),
    'copies', (select coalesce(sum(copies), 0) from c),
    'listed', (select count(*) from public.vw_market),
    'sales7', (select count(*) from public.vw_market_sales where at > now() - interval '7 days'),
    'rarest', (select coalesce(jsonb_agg(jsonb_build_object('card', card, 'owners', owners, 'copies', copies)), '[]'::jsonb)
               from (select * from c order by owners asc, copies asc, card limit least(greatest(lim, 1), 100)) r),
    'common', (select coalesce(jsonb_agg(jsonb_build_object('card', card, 'owners', owners, 'copies', copies)), '[]'::jsonb)
               from (select * from c order by owners desc, copies desc limit 12) r));
$$;
revoke all on function public.vw_economy(integer) from public;
grant execute on function public.vw_economy(integer) to anon, authenticated;

-- What moves card values: sales in the last 7 days and cards listed now,
-- for every card with any market activity. {card: [sales7, listed]}
create or replace function public.vw_economy_demand()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_object_agg(card, jsonb_build_array(s7, listed)), '{}'::jsonb) from (
    select card, sum(s7)::int as s7, sum(listed)::int as listed from (
      select card, count(*) as s7, 0 as listed from public.vw_market_sales where at > now() - interval '7 days' group by card
      union all
      select card, 0, count(*) from public.vw_market group by card
    ) u group by card
  ) t;
$$;
revoke all on function public.vw_economy_demand() from public;
grant execute on function public.vw_economy_demand() to anon, authenticated;
