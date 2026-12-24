-- XP on VALORANT's scale (website v80 / app 14.1.2): saves marked xp100 hold
-- the new XP; older saves are multiplied by 100. Levels need 100x the XP.
create or replace function public.vw_xp(d jsonb)
returns numeric language sql immutable set search_path = '' as $$
  select coalesce((d->'minigames'->>'xp')::numeric, 0) * case when coalesce((d->'minigames'->>'xp100')::boolean, false) then 1 else 100 end;
$$;
revoke all on function public.vw_xp(jsonb) from public, anon, authenticated;

create or replace function public.vw_top_stat(stat text)
returns table (username text, best integer, pfp text, badges jsonb) language sql stable security definer set search_path = '' as $$
  select split_part(u.email, '@', 1),
         case when stat = 'level' then floor(sqrt(public.vw_xp(v.data) / 4000))::int + 1
              else coalesce((v.data->'minigames'->>'coins')::int, 0) end as best,
         public.vw_pfp(v.data), public.vw_badges(u.id)
  from public.valowish_data v join auth.users u on u.id = v.user_id
  where stat in ('wishcoins', 'level')
    and u.email like '%@users.valowish.app'
    and public.vw_xp(v.data) > 0
    and not coalesce((v.data->'cardBook'->>'private')::boolean, false)
  order by 2 desc, public.vw_xp(v.data) desc
  limit 20;
$$;
revoke all on function public.vw_top_stat(text) from public;
grant execute on function public.vw_top_stat(text) to anon, authenticated;

create or replace function public.vw_collector_card(u_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_strip_nulls(jsonb_build_object(
    'username', split_part(u.email, '@', 1),
    'pfp', public.vw_pfp(v.data),
    'badges', public.vw_badges(u.id),
    'xp', public.vw_xp(v.data)::bigint,
    'coins', coalesce((v.data->'minigames'->>'coins')::int, 0),
    'unique', (select count(*) from jsonb_each(case when jsonb_typeof(v.data->'cardBook'->'cards') = 'object' then v.data->'cardBook'->'cards' else '{}'::jsonb end) c where (c.value)::text ~ '^[0-9]+$' and (c.value)::int > 0)))
  from auth.users u join public.valowish_data v on v.user_id = u.id
  where u.id = u_id;
$$;
revoke all on function public.vw_collector_card(uuid) from public, anon, authenticated;
