-- VALOWISH 39.1. No new tables, nothing copied: a card's market answer also has
-- the listings of your friends (all of them, not only the 40 cheapest).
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
    'friends', coalesce((select jsonb_agg(x) from (
        select jsonb_build_object('id', m.id, 'card', m.card, 'name', m.name, 'price', m.price, 'at', m.created_at,
                                  'seller', public.vw_uname(m.seller), 'mine', false) as x
          from public.vw_market m
         where m.card = c and m.seller <> all ((select public.vw_hidden_ids())::uuid[])
           and m.seller in (select case when f.from_id = auth.uid() then f.to_id else f.from_id end
                              from public.vw_friend_requests f where f.accepted and auth.uid() in (f.from_id, f.to_id))
         order by m.price, m.created_at limit 200) q), '[]'::jsonb),
    'sales', coalesce((select jsonb_agg(jsonb_build_object('p', s.price, 'at', s.at) order by s.at desc)
                         from (select price, at from public.vw_market_sales where card = c order by at desc limit 20) s), '[]'::jsonb));
$$;
revoke all on function public.vw_market_card(text) from public, anon;
grant execute on function public.vw_market_card(text) to authenticated;

select 'ok' as v391;
