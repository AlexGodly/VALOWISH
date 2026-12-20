-- VALOWISH 8.0 (website v62): find people and see their page from their Riot profile.
-- Both only read the one synced row live, nothing is copied, and both respect the
-- owner's switches: search lists only people whose link is their username, and a Riot
-- profile shows a page only when that account is on the page and "findable" is not off.

-- Search VALOWISH users by username (only people who chose their username as their link).
create or replace function public.search_valowish_users(q text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  res jsonb;
begin
  if q is null or char_length(trim(q)) < 2 or char_length(q) > 40 then return '[]'::jsonb; end if;
  select coalesce(jsonb_agg(x order by x->>'username'), '[]'::jsonb) into res from (
    select jsonb_strip_nulls(jsonb_build_object(
      'username', split_part(u.email, '@', 1),
      'name', case when coalesce((v.data->'share'->'sections'->>'riotId')::boolean, true) then v.data->>'name' end,
      'card', case when coalesce((v.data->'share'->'sections'->>'level')::boolean, true)
                then (select l.value->'gear'->>'card' from jsonb_each(coalesce(v.data->'riotLive', '{}'::jsonb)) l
                      where coalesce((v.data->'share'->'accounts'->>l.key)::boolean, true) limit 1) end,
      'accounts', (select count(*) from jsonb_object_keys(coalesce(v.data->'riotProfiles', '{}'::jsonb)) k
                   where coalesce((v.data->'share'->'accounts'->>k)::boolean, true))
    )) x
    from public.valowish_data v join auth.users u on u.id = v.user_id
    where u.email like '%@users.valowish.app'
      and split_part(u.email, '@', 1) like '%' || replace(replace(lower(trim(q)), '%', ''), '_', '\_') || '%'
      and coalesce((v.data->'share'->>'on')::boolean, false)
      and coalesce((v.data->'share'->>'byName')::boolean, false)
    limit 20
  ) s;
  return res;
end;
$$;
revoke all on function public.search_valowish_users(text) from public;
grant execute on function public.search_valowish_users(text) to anon, authenticated;

-- The VALOWISH page of a Riot account, for player profiles (same filtering as the link).
create or replace function public.shared_profile_for_riot(riot_puuid text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  sid text;
  res jsonb;
begin
  if riot_puuid is null or char_length(riot_puuid) <> 36 then return null; end if;
  select v.data->'share'->>'id' into sid from public.valowish_data v
    where v.data->'riotProfiles' ? riot_puuid
      and coalesce((v.data->'share'->>'on')::boolean, false)
      and coalesce((v.data->'share'->>'findable')::boolean, true)
      and coalesce((v.data->'share'->'accounts'->>riot_puuid)::boolean, true)
    limit 1;
  if sid is null then return null; end if;
  res := public.shared_profile(sid);
  if res is null then return null; end if;
  return res || jsonb_build_object('focus', riot_puuid);
end;
$$;
revoke all on function public.shared_profile_for_riot(text) from public;
grant execute on function public.shared_profile_for_riot(text) to anon, authenticated;
