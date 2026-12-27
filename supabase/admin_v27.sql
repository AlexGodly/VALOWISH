-- VALOWISH 27.7: the admin users list shows each user's VALOWISH picture and
-- background. Nothing is copied.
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
      'bg', nullif(left(coalesce(v.data->>'collectorBg', ''), 80), '')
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
