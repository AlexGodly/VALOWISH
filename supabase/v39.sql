-- VALOWISH 39.0. No new tables, nothing copied: four questions the player
-- market can ask, and badges next to names.

-- What a card usually sells for (its last sales).
create or replace function public.vw_market_median(c text)
returns integer language sql stable security definer set search_path = '' as $$
  select (percentile_cont(0.5) within group (order by price))::int from public.vw_market_sales where card = c;
$$;
revoke all on function public.vw_market_median(text) from public, anon, authenticated;

-- 1) Search with everything the filters ask for: cards you don't have, what you
--    can pay, one seller, below the usual price. Best deals first is 'deal'.
create or replace function public.vw_market_search4(q text, kinds text[], sort text default 'new', opts jsonb default '{}', lim integer default 60, off integer default 0)
returns jsonb language sql stable security definer set search_path = '' as $$
  with mine as (
    select case when jsonb_typeof(d.data->'cardBook'->'cards') = 'object' then d.data->'cardBook'->'cards' else '{}'::jsonb end as c
      from public.valowish_data d where d.user_id = auth.uid()),
  found as (
    select m.id, m.card, m.name, m.price, m.created_at, m.seller, v.v
      from public.vw_market m
      left join lateral (select public.vw_market_median(m.card) as v) v on true
     where m.seller is distinct from auth.uid() and m.seller <> all ((select public.vw_hidden_ids())::uuid[])
       and (coalesce(q, '') = '' or m.name ilike '%' || replace(replace(left(q, 40), '%', ''), '_', '\_') || '%'
            or public.vw_uname(m.seller) ilike replace(replace(left(q, 40), '%', ''), '_', '\_') || '%')
       and m.price between coalesce((opts->>'min')::int, 0) and coalesce((opts->>'max')::int, 1000000)
       and (coalesce(opts->>'seller', '') = '' or public.vw_uname(m.seller) = lower(opts->>'seller'))
       and (coalesce(opts->>'card', '') = '' or m.card = opts->>'card')
       and (coalesce((opts->>'missing')::boolean, false) = false or not coalesce((select mine.c ? m.card from mine), false))
       and (coalesce((opts->>'below')::boolean, false) = false or m.price < v.v)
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
       case when sort = 'deal' then (m.price - v.v)::float / greatest(v.v, 1) end asc nulls last,
       m.created_at desc, m.id
     limit least(greatest(lim, 1), 200) offset greatest(off, 0))
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', f.id, 'card', f.card, 'name', f.name, 'price', f.price, 'at', f.created_at,
                                                                'seller', public.vw_uname(f.seller), 'mine', false, 'value', f.v))), '[]'::jsonb) from found f;
$$;
revoke all on function public.vw_market_search4(text, text[], text, jsonb, integer, integer) from public, anon;
grant execute on function public.vw_market_search4(text, text[], text, jsonb, integer, integer) to authenticated;

-- 2) Suggestions while you type: each card once, how many are for sale and from
--    which price, and sellers by name.
create or replace function public.vw_market_suggest(q text)
returns jsonb language sql stable security definer set search_path = '' as $$
  with w as (select replace(replace(left(trim(q), 40), '%', ''), '_', '\_') as t),
  l as (select m.card, max(m.name) as name, count(*) as n, min(m.price) as price
          from public.vw_market m, w
         where length(w.t) >= 2 and m.seller is distinct from auth.uid() and m.seller <> all ((select public.vw_hidden_ids())::uuid[]) and m.name ilike '%' || w.t || '%'
         group by m.card, w.t
         order by (max(m.name) ilike w.t || '%') desc, count(*) desc, min(m.price) limit 8),
  s as (select public.vw_uname(m.seller) as u, count(*) as n
          from public.vw_market m, w
         where length(w.t) >= 2 and m.seller is distinct from auth.uid() and m.seller <> all ((select public.vw_hidden_ids())::uuid[])
           and (public.vw_uname(m.seller) ilike w.t || '%' or public.vw_name((select d.data from public.valowish_data d where d.user_id = m.seller)) ilike w.t || '%')
         group by m.seller order by count(*) desc limit 3)
  select jsonb_build_object(
    'cards', coalesce((select jsonb_agg(jsonb_build_object('card', card, 'name', name, 'n', n, 'price', price)) from l), '[]'::jsonb),
    'sellers', coalesce((select jsonb_agg(jsonb_build_object('u', u, 'n', n)) from s), '[]'::jsonb));
$$;
revoke all on function public.vw_market_suggest(text) from public, anon;
grant execute on function public.vw_market_suggest(text) to authenticated;

-- 3) Everything the market knows about one card: who sells it (cheapest first)
--    and its last sales.
create or replace function public.vw_market_card(c text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'n', (select count(*) from public.vw_market m where m.card = c),
    'value', public.vw_market_median(c),
    'listings', coalesce((select jsonb_agg(x) from (
        select jsonb_build_object('id', m.id, 'card', m.card, 'name', m.name, 'price', m.price, 'at', m.created_at,
                                  'seller', public.vw_uname(m.seller), 'mine', m.seller = auth.uid()) as x
          from public.vw_market m where m.card = c and m.seller <> all ((select public.vw_hidden_ids())::uuid[])
         order by m.price, m.created_at limit 40) q), '[]'::jsonb),
    'sales', coalesce((select jsonb_agg(jsonb_build_object('p', s.price, 'at', s.at) order by s.at desc)
                         from (select price, at from public.vw_market_sales where card = c order by at desc limit 20) s), '[]'::jsonb));
$$;
revoke all on function public.vw_market_card(text) from public, anon;
grant execute on function public.vw_market_card(text) to authenticated;

-- 4) Names and pictures now come with the badge someone shows.
create or replace function public.vw_people(names text[])
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_object_agg(split_part(u.email, '@', 1), jsonb_strip_nulls(jsonb_build_object('n', public.vw_name(v.data), 'p', public.vw_pfp(v.data), 'b', public.vw_badges(u.id)->0))), '{}'::jsonb)
  from (select distinct lower(trim(x)) || '@users.valowish.app' as email from unnest(names[1:80]) x) q
  join auth.users u on u.email = q.email left join public.valowish_data v on v.user_id = u.id;
$$;

-- Deals leave out people you blocked, like the rest of the market.
create or replace function public.vw_market_deals(lim integer default 24)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(x order by off desc), '[]'::jsonb) from (
    select jsonb_build_object('id', m.id, 'card', m.card, 'name', m.name, 'price', m.price, 'at', m.created_at,
      'seller', public.vw_uname(m.seller), 'mine', m.seller = auth.uid(), 'value', v.median) x,
      (v.median - m.price)::float / greatest(v.median, 1) as off
    from public.vw_market m
    join (select card, (percentile_cont(0.5) within group (order by price))::int as median from public.vw_market_sales group by card having count(*) >= 2) v on v.card = m.card
    where m.price < v.median and m.seller <> all ((select public.vw_hidden_ids())::uuid[])
    order by (v.median - m.price)::float / greatest(v.median, 1) desc
    limit least(greatest(lim, 1), 60)
  ) d;
$$;

select 'ok' as v39;
