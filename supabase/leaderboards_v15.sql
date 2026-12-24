-- WishCoins and Level leaderboards (website v79 / app 14.1.1). Read live from
-- each account's minigames data; hidden collections are left out.
create or replace function public.vw_top_stat(stat text)
returns table (username text, best integer, pfp text, badges jsonb) language sql stable security definer set search_path = '' as $$
  select split_part(u.email, '@', 1),
         case when stat = 'level' then floor(sqrt(coalesce((v.data->'minigames'->>'xp')::numeric, 0) / 40))::int + 1
              else coalesce((v.data->'minigames'->>'coins')::int, 0) end as best,
         public.vw_pfp(v.data), public.vw_badges(u.id)
  from public.valowish_data v join auth.users u on u.id = v.user_id
  where stat in ('wishcoins', 'level')
    and u.email like '%@users.valowish.app'
    and coalesce((v.data->'minigames'->>'xp')::numeric, 0) > 0
    and not coalesce((v.data->'cardBook'->>'private')::boolean, false)
  order by 2 desc, coalesce((v.data->'minigames'->>'xp')::numeric, 0) desc
  limit 20;
$$;
revoke all on function public.vw_top_stat(text) from public;
grant execute on function public.vw_top_stat(text) to anon, authenticated;
