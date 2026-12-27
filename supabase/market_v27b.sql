-- VALOWISH 27.9: market history (what you bought and sold, kept 30 days),
-- a live feed of the last sales (cleared every 20), and names, pictures and
-- backgrounds on the top traders. Only the history rows are deleted, never
-- the sales themselves.
create table if not exists public.vw_market_history (
  id bigint generated always as identity primary key,
  buyer uuid not null, seller uuid not null,
  card text not null, name text not null default '', price integer not null,
  at timestamptz not null default now()
);
create index if not exists vw_market_history_buyer on public.vw_market_history (buyer, at desc);
create index if not exists vw_market_history_seller on public.vw_market_history (seller, at desc);
alter table public.vw_market_history enable row level security;
revoke all on public.vw_market_history from anon, authenticated;

create table if not exists public.vw_market_live (
  id bigint generated always as identity primary key,
  buyer uuid not null, seller uuid not null,
  card text not null, name text not null default '', price integer not null,
  at timestamptz not null default now()
);
alter table public.vw_market_live enable row level security;
revoke all on public.vw_market_live from anon, authenticated;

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
  -- 27.9: history (kept 30 days) and the live feed (cleared at 20).
  delete from public.vw_market_history where at < now() - interval '30 days';
  insert into public.vw_market_history (buyer, seller, card, name, price) values (auth.uid(), m.seller, m.card, coalesce(m.name, ''), m.price);
  if (select count(*) from public.vw_market_live) >= 20 then delete from public.vw_market_live; end if;
  insert into public.vw_market_live (buyer, seller, card, name, price) values (auth.uid(), m.seller, m.card, coalesce(m.name, ''), m.price);
  return jsonb_build_object('card', m.card, 'price', m.price, 'seller', public.vw_uname(m.seller));
end;
$$;

create or replace function public.vw_market_top(by text default 'sold', period text default 'week', lim integer default 20)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(x), '[]'::jsonb) from (
    select jsonb_build_object('u', public.vw_uname(p.user_id),
      'sold', case when period = 'week' then (case when p.wk = date_trunc('week', now())::date then p.sold_w else 0 end) else p.sold end,
      'earned', case when period = 'week' then (case when p.wk = date_trunc('week', now())::date then p.earned_w else 0 end) else p.earned end,
      'listings', (select count(*) from public.vw_market m where m.seller = p.user_id),
      'name', nullif(v.data->>'name', ''), 'pfp', public.vw_pfp(v.data), 'bg', nullif(left(coalesce(v.data->>'collectorBg', ''), 80), '')) x
    from public.vw_market_people p left join public.valowish_data v on v.user_id = p.user_id
    where case when period = 'week' then p.wk = date_trunc('week', now())::date and p.sold_w > 0 else p.sold > 0 end
    order by
      case when by = 'earned' then (case when period = 'week' then p.earned_w else p.earned end) else (case when period = 'week' then p.sold_w else p.sold end) end desc,
      case when by = 'earned' then (case when period = 'week' then p.sold_w else p.sold end) else (case when period = 'week' then p.earned_w else p.earned end) end desc
    limit least(greatest(lim, 1), 50)
  ) s;
$$;
revoke all on function public.vw_market_top(text, text, integer) from public;
grant execute on function public.vw_market_top(text, text, integer) to anon, authenticated;

-- Your history: 'bought' or 'sold', newest first.
create or replace function public.vw_market_history_mine(kind text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('card', h.card, 'name', h.name, 'price', h.price, 'at', h.at,
      'who', public.vw_uname(case when kind = 'sold' then h.buyer else h.seller end)) order by h.at desc), '[]'::jsonb)
  from (select * from public.vw_market_history
        where at > now() - interval '30 days' and ((kind = 'sold' and seller = auth.uid()) or (kind = 'bought' and buyer = auth.uid()))
        order by at desc limit 1000) h;
$$;
revoke all on function public.vw_market_history_mine(text) from public, anon;
grant execute on function public.vw_market_history_mine(text) to authenticated;

-- The live feed: the latest sales (up to 20).
create or replace function public.vw_market_live_feed()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('card', l.card, 'name', l.name, 'price', l.price, 'at', l.at,
      'buyer', public.vw_uname(l.buyer), 'seller', public.vw_uname(l.seller)) order by l.at desc), '[]'::jsonb)
  from public.vw_market_live l;
$$;
revoke all on function public.vw_market_live_feed() from public;
grant execute on function public.vw_market_live_feed() to anon, authenticated;
