-- Player market 18.0 (website v96): sell many cards at once (100 listings per
-- player), and search with kinds, price range and sorting. Skins are saved
-- by their bare uuid, so the "skins" kind is "no prefix".

create or replace function public.vw_market_list_many(items jsonb)
returns integer language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
  if auth.uid() is null then raise exception 'Log in to sell to other players'; end if;
  if jsonb_typeof(items) <> 'array' or jsonb_array_length(items) not between 1 and 50 then raise exception 'List 1 to 50 cards at a time'; end if;
  if (select count(*) from public.vw_market where seller = auth.uid()) + jsonb_array_length(items) > 100 then raise exception 'You can have 100 cards on the market at once'; end if;
  insert into public.vw_market (seller, card, name, price)
  select auth.uid(), x->>'card', left(coalesce(x->>'name', ''), 80), (x->>'price')::int
  from jsonb_array_elements(items) x
  where char_length(coalesce(x->>'card', '')) between 3 and 120 and (x->>'price')::int between 1 and 1000000;
  get diagnostics n = row_count;
  return n;
end;
$$;
revoke all on function public.vw_market_list_many(jsonb) from public, anon;
grant execute on function public.vw_market_list_many(jsonb) to authenticated;

create or replace function public.vw_market_list(card text, name text, price integer)
returns uuid language plpgsql security definer set search_path = '' as $$
declare r uuid;
begin
  if auth.uid() is null then raise exception 'Log in to sell to other players'; end if;
  if (select count(*) from public.vw_market where seller = auth.uid()) >= 100 then raise exception 'You can have 100 cards on the market at once'; end if;
  insert into public.vw_market (seller, card, name, price) values (auth.uid(), vw_market_list.card, left(coalesce(vw_market_list.name, ''), 80), vw_market_list.price) returning id into r;
  return r;
end;
$$;

-- kinds: '' (all), 'skins', 'buddies', …, 'val' (every VALORANT kind), 'tcg' (every card game), 'tcg:pokemon'.
-- sort: 'new' (default), 'cheap', 'expensive', 'name'.
create or replace function public.vw_market_search2(q text, kinds text[], sort text default 'new', min_price integer default 0, max_price integer default 1000000, lim integer default 60, off integer default 0)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(x), '[]'::jsonb) from (
    select jsonb_build_object('id', m.id, 'card', m.card, 'name', m.name, 'price', m.price, 'at', m.created_at,
                              'seller', public.vw_uname(m.seller), 'mine', m.seller = auth.uid()) x
    from public.vw_market m
    where (coalesce(q, '') = '' or m.name ilike '%' || replace(replace(left(q, 40), '%', ''), '_', '\_') || '%')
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
$$;
revoke all on function public.vw_market_search2(text, text[], text, integer, integer, integer, integer) from public;
grant execute on function public.vw_market_search2(text, text[], text, integer, integer, integer, integer) to anon, authenticated;
