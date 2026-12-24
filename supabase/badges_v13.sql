-- Badges and pictures (website v77 / app 14.0.1).
-- OG for pkingsnr too. Riot profiles connected to a VALOWISH account show its
-- badges and join date even when that account's page is off. VALOWISH pictures
-- fall back to the first Riot account's player card, like the app does.

create or replace function public.vw_badges(uid uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce((select case lower(split_part(u.email, '@', 1))
      when 'alexgodly' then '["owner"]'::jsonb
      when 'piesda' then '["og"]'::jsonb
      when 'pkingsnr' then '["og"]'::jsonb
    end from auth.users u where u.id = uid), '[]'::jsonb);
$$;
revoke all on function public.vw_badges(uuid) from public, anon, authenticated;

-- The picture: the chosen card, else the first Riot account (in account order) with a card.
create or replace function public.vw_pfp(d jsonb)
returns text language sql immutable set search_path = '' as $$
  select coalesce(
    nullif(lower(d->>'pfp'), ''),
    (select nullif(lower(coalesce(nullif(p.value->'identity'->>'card', ''), p.value->'data'->'gearSnapshot'->>'card', d->'riotLive'->p.key->'gear'->>'card')), '')
       from jsonb_each(case when jsonb_typeof(d->'riotProfiles') = 'object' then d->'riotProfiles' else '{}'::jsonb end) p
       left join lateral (select o.n from jsonb_array_elements_text(case when jsonb_typeof(d->'riotOrder') = 'array' then d->'riotOrder' else '[]'::jsonb end) with ordinality o(id, n) where o.id = p.key) ord on true
      where nullif(coalesce(nullif(p.value->'identity'->>'card', ''), p.value->'data'->'gearSnapshot'->>'card', d->'riotLive'->p.key->'gear'->>'card'), '') is not null
      order by ord.n nulls last, p.key limit 1),
    (select nullif(lower(l.value->'gear'->>'card'), '') from jsonb_each(case when jsonb_typeof(d->'riotLive') = 'object' then d->'riotLive' else '{}'::jsonb end) l
      where nullif(l.value->'gear'->>'card', '') is not null limit 1));
$$;
revoke all on function public.vw_pfp(jsonb) from public, anon, authenticated;

create or replace function public.vw_user_card(uid uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_strip_nulls(jsonb_build_object(
    'username', split_part(u.email, '@', 1),
    'name', case when coalesce((v.data->'share'->'sections'->>'riotId')::boolean, true) then v.data->>'name' end,
    'pfp', public.vw_pfp(v.data),
    'page', coalesce((v.data->'share'->>'on')::boolean, false),
    'joined', u.created_at,
    'badges', public.vw_badges(u.id)
  ))
  from auth.users u left join public.valowish_data v on v.user_id = u.id
  where u.id = uid;
$$;
revoke all on function public.vw_user_card(uuid) from public;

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
      'card', public.vw_pfp(v.data),
      'badges', public.vw_badges(u.id),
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

-- Badges and VALOWISH-since date for any Riot account connected to a VALOWISH account.
create or replace function public.vw_riot_badges(riot_puuid text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('joined', u.created_at, 'badges', public.vw_badges(u.id))
  from public.valowish_data v join auth.users u on u.id = v.user_id
  where riot_puuid is not null and char_length(riot_puuid) = 36 and v.data->'riotProfiles' ? riot_puuid
  order by u.created_at limit 1;
$$;
revoke all on function public.vw_riot_badges(text) from public;
grant execute on function public.vw_riot_badges(text) to anon, authenticated;
