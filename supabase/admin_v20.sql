-- Admin, gift codes and badges (website v96 / app 18.0).
-- Nothing is copied: users are read straight from auth.users and
-- valowish_data. New tables hold only admins, codes (and who redeemed them),
-- badge designs and who has which badge. Passwords can't be read by anyone
-- (they're one-way hashes); an admin can only set a new one.

create table if not exists public.vw_admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  added_at timestamptz not null default now()
);
alter table public.vw_admins enable row level security;
revoke all on public.vw_admins from anon, authenticated;

-- alexgodly is always an admin; others are added by an admin.
create or replace function public.vw_is_admin(u uuid default auth.uid())
returns boolean language sql stable security definer set search_path = '' as $$
  select u is not null and (
    exists (select 1 from auth.users where id = u and lower(email) = 'alexgodly@users.valowish.app')
    or exists (select 1 from public.vw_admins where user_id = u));
$$;
revoke all on function public.vw_is_admin(uuid) from public, anon;
grant execute on function public.vw_is_admin(uuid) to authenticated;

create or replace function public.vw_admin_check()
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.vw_is_admin(auth.uid()) then raise exception 'Admins only'; end if;
end;
$$;
revoke all on function public.vw_admin_check() from public, anon, authenticated;

-- ---------------------------------------------------------------- badges

create table if not exists public.vw_badge_defs (
  id text primary key check (id ~ '^[a-z0-9_-]{2,24}$'),
  name text not null check (char_length(name) between 1 and 40),
  label text not null default '' check (char_length(label) <= 4),   -- letters or an emoji
  icon text not null default '' check (char_length(icon) <= 300),   -- a picture link (optional)
  color text not null default '#FF4655' check (color ~ '^#[0-9A-Fa-f]{6}$'),
  description text not null default '' check (char_length(description) <= 200),
  created_at timestamptz not null default now()
);
alter table public.vw_badge_defs enable row level security;
revoke all on public.vw_badge_defs from anon, authenticated;

create table if not exists public.vw_user_badges (
  user_id uuid not null references auth.users(id) on delete cascade,
  badge text not null references public.vw_badge_defs(id) on delete cascade,
  given_at timestamptz not null default now(),
  primary key (user_id, badge)
);
alter table public.vw_user_badges enable row level security;
revoke all on public.vw_user_badges from anon, authenticated;

-- Every badge design (small list; the app keeps it for the session).
create or replace function public.vw_badge_list()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'label', label, 'icon', icon, 'color', color, 'description', description) order by created_at), '[]'::jsonb)
  from public.vw_badge_defs;
$$;
revoke all on function public.vw_badge_list() from public;
grant execute on function public.vw_badge_list() to anon, authenticated;

-- A user's badges: the one they chose to show first, then the rest.
create or replace function public.vw_badges(uid uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  with b as (
    select x.b, x.o from (
      select case lower(split_part(u.email, '@', 1)) when 'alexgodly' then 'owner' when 'piesda' then 'og' when 'pkingsnr' then 'og' end as b, 0 as o
        from auth.users u where u.id = uid
      union all
      select ub.badge, 1 from public.vw_user_badges ub where ub.user_id = uid
    ) x where x.b is not null
  ), pick as (
    select nullif(v.data->>'badge', '') as p from public.valowish_data v where v.user_id = uid
  )
  select coalesce(jsonb_agg(b.b order by (b.b = (select p from pick)) desc nulls last, b.o, b.b), '[]'::jsonb) from (select distinct on (b) b, o from b order by b, o) b;
$$;
revoke all on function public.vw_badges(uuid) from public, anon, authenticated;

-- Your own badges (all of them), for the Badges tab.
create or replace function public.vw_my_badges()
returns jsonb language sql stable security definer set search_path = '' as $$
  select public.vw_badges(auth.uid());
$$;
revoke all on function public.vw_my_badges() from public, anon;
grant execute on function public.vw_my_badges() to authenticated;

-- ---------------------------------------------------------------- gift codes

create table if not exists public.vw_codes (
  code text primary key check (code ~ '^[A-Z0-9-]{4,32}$'),
  reward jsonb not null,           -- {coins, xp, cards:[], badges:[], pictures:[]}
  max_uses integer not null default 1 check (max_uses between 1 and 1000000),
  uses integer not null default 0,
  expires timestamptz,
  note text not null default '' check (char_length(note) <= 120),
  created_at timestamptz not null default now()
);
alter table public.vw_codes enable row level security;
revoke all on public.vw_codes from anon, authenticated;

create table if not exists public.vw_code_uses (
  code text not null references public.vw_codes(code) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  primary key (code, user_id)
);
alter table public.vw_code_uses enable row level security;
revoke all on public.vw_code_uses from anon, authenticated;

-- Redeeming: once per account, while uses last and before it expires. The
-- app adds the WishCoins, XP, cards and pictures; badges are given here.
create or replace function public.vw_redeem(code text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.vw_codes; k text := upper(trim(code));
begin
  if auth.uid() is null then raise exception 'Log in to redeem a code'; end if;
  select * into c from public.vw_codes where vw_codes.code = k for update;
  if c.code is null then raise exception 'That code doesn''t exist'; end if;
  if c.expires is not null and c.expires < now() then raise exception 'That code has expired'; end if;
  if c.uses >= c.max_uses then raise exception 'That code has been used up'; end if;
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

-- ---------------------------------------------------------------- admin

create or replace function public.vw_uname_of(u uuid)
returns text language sql stable security definer set search_path = '' as $$
  select split_part(email, '@', 1) from auth.users where id = u;
$$;
revoke all on function public.vw_uname_of(uuid) from public, anon, authenticated;

-- Users, newest first, searched by username, email, name or Riot ID.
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
      'riot', coalesce((select jsonb_agg(coalesce(p.value->'identity'->>'riotId', p.value->>'name', p.key)) from jsonb_each(case when jsonb_typeof(v.data->'riotProfiles') = 'object' then v.data->'riotProfiles' else '{}'::jsonb end) p), '[]'::jsonb),
      'badges', public.vw_badges(u.id),
      'admin', public.vw_is_admin(u.id)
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

create or replace function public.vw_admin_count()
returns integer language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  return (select count(*) from auth.users);
end;
$$;
revoke all on function public.vw_admin_count() from public, anon;
grant execute on function public.vw_admin_count() to authenticated;

-- A new password for someone (they sign in with it from then on).
create or replace function public.vw_admin_set_password(target uuid, pw text)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  if char_length(pw) < 6 then raise exception 'Passwords need at least 6 characters'; end if;
  update auth.users set encrypted_password = extensions.crypt(pw, extensions.gen_salt('bf')), updated_at = now() where id = target;
  return found;
end;
$$;
revoke all on function public.vw_admin_set_password(uuid, text) from public, anon;
grant execute on function public.vw_admin_set_password(uuid, text) to authenticated;

-- A new username (VALOWISH accounts sign in with username@users.valowish.app).
create or replace function public.vw_admin_set_username(target uuid, uname text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare e text := lower(trim(uname)) || '@users.valowish.app';
begin
  perform public.vw_admin_check();
  if lower(trim(uname)) !~ '^[a-z0-9_.]{3,20}$' then raise exception 'Usernames are 3 to 20 letters, numbers, _ or .'; end if;
  if exists (select 1 from auth.users where lower(email) = e and id <> target) then raise exception 'That username is taken'; end if;
  update auth.users set email = e, updated_at = now() where id = target;
  update auth.identities set identity_data = jsonb_set(identity_data, '{email}', to_jsonb(e)), updated_at = now() where user_id = target and provider = 'email';
  return true;
end;
$$;
revoke all on function public.vw_admin_set_username(uuid, text) from public, anon;
grant execute on function public.vw_admin_set_username(uuid, text) to authenticated;

create or replace function public.vw_admin_set_admin(target uuid, on_ boolean)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  if on_ then
    insert into public.vw_admins (user_id) values (target) on conflict do nothing;
  else
    delete from public.vw_admins where user_id = target;
  end if;
  return true;
end;
$$;
revoke all on function public.vw_admin_set_admin(uuid, boolean) from public, anon;
grant execute on function public.vw_admin_set_admin(uuid, boolean) to authenticated;

create or replace function public.vw_admin_save_badge(b jsonb)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  insert into public.vw_badge_defs (id, name, label, icon, color, description)
  values (lower(b->>'id'), b->>'name', coalesce(b->>'label', ''), coalesce(b->>'icon', ''), coalesce(b->>'color', '#FF4655'), coalesce(b->>'description', ''))
  on conflict (id) do update set name = excluded.name, label = excluded.label, icon = excluded.icon, color = excluded.color, description = excluded.description;
  return true;
end;
$$;
revoke all on function public.vw_admin_save_badge(jsonb) from public, anon;
grant execute on function public.vw_admin_save_badge(jsonb) to authenticated;

create or replace function public.vw_admin_delete_badge(badge text)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  delete from public.vw_badge_defs where id = badge;
  return found;
end;
$$;
revoke all on function public.vw_admin_delete_badge(text) from public, anon;
grant execute on function public.vw_admin_delete_badge(text) to authenticated;

create or replace function public.vw_admin_give_badge(target uuid, badge text, on_ boolean)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  if on_ then
    insert into public.vw_user_badges (user_id, badge) values (target, badge) on conflict do nothing;
  else
    delete from public.vw_user_badges where user_id = target and vw_user_badges.badge = vw_admin_give_badge.badge;
  end if;
  return true;
end;
$$;
revoke all on function public.vw_admin_give_badge(uuid, text, boolean) from public, anon;
grant execute on function public.vw_admin_give_badge(uuid, text, boolean) to authenticated;

create or replace function public.vw_admin_save_code(c jsonb)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  insert into public.vw_codes (code, reward, max_uses, expires, note)
  values (upper(c->>'code'), coalesce(c->'reward', '{}'::jsonb), coalesce((c->>'max_uses')::int, 1), nullif(c->>'expires', '')::timestamptz, coalesce(c->>'note', ''))
  on conflict (code) do update set reward = excluded.reward, max_uses = excluded.max_uses, expires = excluded.expires, note = excluded.note;
  return true;
end;
$$;
revoke all on function public.vw_admin_save_code(jsonb) from public, anon;
grant execute on function public.vw_admin_save_code(jsonb) to authenticated;

create or replace function public.vw_admin_codes()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  return (select coalesce(jsonb_agg(jsonb_build_object('code', code, 'reward', reward, 'max_uses', max_uses, 'uses', uses, 'expires', expires, 'note', note, 'at', created_at) order by created_at desc), '[]'::jsonb) from public.vw_codes);
end;
$$;
revoke all on function public.vw_admin_codes() from public, anon;
grant execute on function public.vw_admin_codes() to authenticated;

create or replace function public.vw_admin_delete_code(k text)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  delete from public.vw_codes where code = upper(k);
  return found;
end;
$$;
revoke all on function public.vw_admin_delete_code(text) from public, anon;
grant execute on function public.vw_admin_delete_code(text) to authenticated;
