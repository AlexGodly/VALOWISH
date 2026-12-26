-- VALOWISH 18.0.1: collector backgrounds, app settings (Discord link),
-- unlimited gift codes, admin overview, market tabs. Small tables only.

-- ---------------------------------------------------------------- collector background
-- The background is a card id kept in the owner's own data ('collectorBg').
create or replace function public.vw_collector(uname text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select public.vw_collector_card(u.id) || jsonb_strip_nulls(jsonb_build_object(
    'joined', u.created_at,
    'earned', coalesce((public.vw_mg(v.data)->>'earned')::int, 0),
    'packs', coalesce((public.vw_cb(v.data)->>'packs')::int, 0),
    'checkIn', public.vw_cb(v.data)->'checkIn',
    'games', public.vw_mg(v.data)->'games',
    'bg', nullif(left(coalesce(v.data->>'collectorBg', ''), 80), ''),
    'cards', case when jsonb_typeof(public.vw_cb(v.data)->'cards') = 'object' then public.vw_cb(v.data)->'cards' else '{}'::jsonb end,
    'recent', public.vw_cb(v.data)->'recent'))
  from auth.users u join public.valowish_data v on v.user_id = u.id
  where uname is not null and u.email = lower(trim(uname)) || '@users.valowish.app'
    and not coalesce((public.vw_cb(v.data)->>'private')::boolean, false);
$$;
revoke all on function public.vw_collector(text) from public;
grant execute on function public.vw_collector(text) to anon, authenticated;

-- ---------------------------------------------------------------- app settings
create table if not exists public.vw_app_settings (
  key text primary key check (key ~ '^[a-z0-9_.]{1,40}$'),
  value text not null default '' check (char_length(value) <= 500),
  updated_at timestamptz not null default now()
);
alter table public.vw_app_settings enable row level security;
revoke all on public.vw_app_settings from anon, authenticated;
insert into public.vw_app_settings (key, value) values ('discord', '') on conflict do nothing;

create or replace function public.vw_settings()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_object_agg(key, value), '{}'::jsonb) from public.vw_app_settings;
$$;
revoke all on function public.vw_settings() from public;
grant execute on function public.vw_settings() to anon, authenticated;

create or replace function public.vw_admin_set_setting(k text, v text)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  insert into public.vw_app_settings (key, value, updated_at) values (k, coalesce(v, ''), now())
  on conflict (key) do update set value = excluded.value, updated_at = now();
  return true;
end;
$$;
revoke all on function public.vw_admin_set_setting(text, text) from public, anon;
grant execute on function public.vw_admin_set_setting(text, text) to authenticated;

-- ---------------------------------------------------------------- unlimited gift codes
-- max_uses 0 = anyone can claim it (still once per account); no expires = never ends.
alter table public.vw_codes drop constraint if exists vw_codes_max_uses_check;
alter table public.vw_codes add constraint vw_codes_max_uses_check check (max_uses between 0 and 1000000);

create or replace function public.vw_redeem(code text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.vw_codes; k text := upper(trim(code));
begin
  if auth.uid() is null then raise exception 'Log in to redeem a code'; end if;
  select * into c from public.vw_codes where vw_codes.code = k for update;
  if c.code is null then raise exception 'That code doesn''t exist'; end if;
  if c.expires is not null and c.expires < now() then raise exception 'That code has expired'; end if;
  if c.max_uses > 0 and c.uses >= c.max_uses then raise exception 'That code has been used up'; end if;
  if exists (select 1 from public.vw_code_uses u where u.code = k and u.user_id = auth.uid()) then raise exception 'You already redeemed that code'; end if;
  insert into public.vw_code_uses (code, user_id) values (k, auth.uid());
  update public.vw_codes set uses = uses + 1 where vw_codes.code = k;
  insert into public.vw_user_badges (user_id, badge)
    select auth.uid(), b from jsonb_array_elements_text(case when jsonb_typeof(c.reward->'badges') = 'array' then c.reward->'badges' else '[]'::jsonb end) b
    where exists (select 1 from public.vw_badge_defs d where d.id = b)
    on conflict do nothing;
  return c.reward;
end;
$$;
revoke all on function public.vw_redeem(text) from public, anon;
grant execute on function public.vw_redeem(text) to authenticated;

create or replace function public.vw_admin_save_code(c jsonb)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  insert into public.vw_codes (code, reward, max_uses, expires, note)
  values (upper(c->>'code'), coalesce(c->'reward', '{}'::jsonb), greatest(coalesce((c->>'max_uses')::int, 1), 0), nullif(c->>'expires', '')::timestamptz, coalesce(c->>'note', ''))
  on conflict (code) do update set reward = excluded.reward, max_uses = excluded.max_uses, expires = excluded.expires, note = excluded.note;
  return true;
end;
$$;
revoke all on function public.vw_admin_save_code(jsonb) from public, anon;
grant execute on function public.vw_admin_save_code(jsonb) to authenticated;

-- Who redeemed a code.
create or replace function public.vw_admin_code_uses(k text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  return (select coalesce(jsonb_agg(split_part(u.email, '@', 1) order by u.email), '[]'::jsonb)
          from public.vw_code_uses c join auth.users u on u.id = c.user_id where c.code = upper(k));
end;
$$;
revoke all on function public.vw_admin_code_uses(text) from public, anon;
grant execute on function public.vw_admin_code_uses(text) to authenticated;

-- ---------------------------------------------------------------- admin overview
create or replace function public.vw_admin_stats()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  return jsonb_build_object(
    'users', (select count(*) from auth.users),
    'new7', (select count(*) from auth.users where created_at > now() - interval '7 days'),
    'active7', (select count(*) from auth.users where last_sign_in_at > now() - interval '7 days'),
    'riot', (select count(*) from public.valowish_data v, jsonb_each(case when jsonb_typeof(v.data->'riotProfiles') = 'object' then v.data->'riotProfiles' else '{}'::jsonb end)),
    'admins', (select count(*) from public.vw_admins) + 1,
    'codes', (select count(*) from public.vw_codes),
    'redeems', (select count(*) from public.vw_code_uses),
    'badges', (select count(*) from public.vw_badge_defs),
    'given', (select count(*) from public.vw_user_badges),
    'listings', (select count(*) from public.vw_market),
    'trades', (select count(*) from public.vw_trades),
    'shares', (select count(*) from public.vw_shares));
end;
$$;
revoke all on function public.vw_admin_stats() from public, anon;
grant execute on function public.vw_admin_stats() to authenticated;

-- ---------------------------------------------------------------- market: others only
create or replace function public.vw_market_search3(q text, kinds text[], sort text default 'new', min_price integer default 0, max_price integer default 1000000, lim integer default 60, off integer default 0)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(x), '[]'::jsonb) from (
    select jsonb_build_object('id', m.id, 'card', m.card, 'name', m.name, 'price', m.price, 'at', m.created_at,
                              'seller', public.vw_uname(m.seller), 'mine', false) x
    from public.vw_market m
    where m.seller is distinct from auth.uid()
      and (coalesce(q, '') = '' or m.name ilike '%' || replace(replace(left(q, 40), '%', ''), '_', '\_') || '%' or public.vw_uname(m.seller) ilike replace(replace(left(q, 40), '%', ''), '_', '\_') || '%')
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
      case when sort = 'old' then m.created_at end asc,
      m.created_at desc
    limit least(greatest(lim, 1), 200) offset greatest(off, 0)
  ) s;
$$;
revoke all on function public.vw_market_search3(text, text[], text, integer, integer, integer, integer) from public;
grant execute on function public.vw_market_search3(text, text[], text, integer, integer, integer, integer) to anon, authenticated;
