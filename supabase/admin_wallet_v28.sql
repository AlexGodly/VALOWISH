-- 28.5 (website v136): admins see and set a user's level and WishCoins.
-- The saved data changes right away, and a delivery tells the user's app to
-- use the new values (so its own copy doesn't put the old ones back).
create or replace function public.vw_admin_users(q text default '', lim integer default 50, off integer default 0)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  return (select coalesce(jsonb_agg(x order by x->>'joined' desc), '[]'::jsonb) from (
    select jsonb_build_object(
      'id', u.id,
      'email', u.email,
      'username', split_part(u.email, '@', 1),
      'joined', u.created_at,
      'lastSeen', u.last_sign_in_at,
      'name', v.data->>'name',
      'riot', coalesce((select jsonb_agg(coalesce(p.value->>'riotId', p.key)) from jsonb_each(case when jsonb_typeof(v.data->'riotProfiles') = 'object' then v.data->'riotProfiles' else '{}'::jsonb end) p), '[]'::jsonb),
      'badges', public.vw_badges(u.id),
      'admin', public.vw_is_admin(u.id),
      'pfp', public.vw_pfp(v.data),
      'bg', nullif(left(coalesce(v.data->>'collectorBg', ''), 80), ''),
      'coins', coalesce((v.data->'minigames'->>'coins')::numeric, 0)::bigint,
      'level', floor(sqrt(public.vw_xp(coalesce(v.data, '{}'::jsonb)) / 4000))::int + 1
    ) x
    from auth.users u left join public.valowish_data v on v.user_id = u.id
    where coalesce(q, '') = ''
       or u.email ilike '%' || q || '%'
       or coalesce(v.data->>'name', '') ilike '%' || q || '%'
       or coalesce(v.data->'riotProfiles', '{}'::jsonb)::text ilike '%' || q || '%'
    order by u.created_at desc
    limit least(greatest(lim, 1), 200) offset greatest(off, 0)
  ) s);
end;
$$;
revoke all on function public.vw_admin_users(text, integer, integer) from public, anon;
grant execute on function public.vw_admin_users(text, integer, integer) to authenticated;

create or replace function public.vw_admin_set_wallet(target uuid, coins_ bigint, level_ integer)
returns void language plpgsql security definer set search_path = '' as $$
declare
  c bigint := greatest(0, least(coalesce(coins_, 0), 2000000000));
  l integer := greatest(1, least(coalesce(level_, 1), 5000));
  x bigint := 4000::bigint * (l - 1) * (l - 1);
begin
  perform public.vw_admin_check();
  update public.valowish_data
     set data = data || jsonb_build_object('minigames',
           coalesce(case when jsonb_typeof(data->'minigames') = 'object' then data->'minigames' end, '{}'::jsonb)
           || jsonb_build_object('coins', c, 'xp', x, 'xp100', true))
   where user_id = target;
  delete from public.vw_inbox where user_id = target and note like '@admin:set %';
  insert into public.vw_inbox (user_id, note) values (target, '@admin:set coins=' || c || ' level=' || l);
end;
$$;
revoke all on function public.vw_admin_set_wallet(uuid, bigint, integer) from public, anon;
grant execute on function public.vw_admin_set_wallet(uuid, bigint, integer) to authenticated;

select 'ok' as admin_wallet;
