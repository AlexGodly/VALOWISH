-- Share links for lists (website v96 / app 18.0): /priority/<id>, /list/<id>
-- and /tierlist/<id>. Nothing is copied: a share is only (owner, kind,
-- profile, list id); opening the link reads the list live from the owner's
-- VALOWISH data, so it always shows the current list. Deleting the share
-- turns the link off.

create table if not exists public.vw_shares (
  id text primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  kind text not null check (kind in ('priority', 'list', 'tierlist')),
  profile text not null default '' check (char_length(profile) <= 40),
  ref text not null default '' check (char_length(ref) <= 60),
  created_at timestamptz not null default now(),
  unique (user_id, kind, profile, ref)
);
alter table public.vw_shares enable row level security;
revoke all on public.vw_shares from anon, authenticated;

create or replace function public.vw_share_create(kind text, profile text, ref text)
returns text language plpgsql security definer set search_path = '' as $$
declare r text;
begin
  if auth.uid() is null then raise exception 'Log in to share'; end if;
  select id into r from public.vw_shares s where s.user_id = auth.uid() and s.kind = vw_share_create.kind and s.profile = coalesce(vw_share_create.profile, '') and s.ref = coalesce(vw_share_create.ref, '');
  if r is not null then return r; end if;
  if (select count(*) from public.vw_shares where user_id = auth.uid()) >= 100 then raise exception 'You have 100 share links already'; end if;
  r := substr(replace(replace(encode(extensions.gen_random_bytes(9), 'base64'), '/', 'x'), '+', 'z'), 1, 10);
  insert into public.vw_shares (id, user_id, kind, profile, ref) values (r, auth.uid(), vw_share_create.kind, coalesce(vw_share_create.profile, ''), coalesce(vw_share_create.ref, ''));
  return r;
end;
$$;
revoke all on function public.vw_share_create(text, text, text) from public, anon;
grant execute on function public.vw_share_create(text, text, text) to authenticated;

create or replace function public.vw_share_delete(share text)
returns boolean language sql security definer set search_path = '' as $$
  with d as (delete from public.vw_shares where id = share and user_id = auth.uid() returning 1) select exists (select 1 from d);
$$;
revoke all on function public.vw_share_delete(text) from public, anon;
grant execute on function public.vw_share_delete(text) to authenticated;

create or replace function public.vw_share_get(share text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'kind', s.kind,
    'owner', split_part(u.email, '@', 1),
    'badges', public.vw_badges(u.id),
    'riot', case when s.profile = '' then null else jsonb_build_object(
      'name', coalesce(v.data->'riotProfiles'->s.profile->>'riotId', ''),
      'card', coalesce(v.data->'riotProfiles'->s.profile->'identity'->>'card', ''),
      'puuid', s.profile) end,
    'list', case s.kind
      when 'priority' then jsonb_build_object('name', 'Priority', 'items', coalesce(db.d->'priority', '[]'::jsonb))
      when 'list' then (select x from jsonb_array_elements(case when jsonb_typeof(db.d->'customLists') = 'array' then db.d->'customLists' else '[]'::jsonb end) x where x->>'id' = s.ref limit 1)
      else (select x from jsonb_array_elements(case when jsonb_typeof(db.d->'tierLists') = 'array' then db.d->'tierLists' else '[]'::jsonb end) x where x->>'id' = s.ref limit 1)
    end)
  from public.vw_shares s
  join auth.users u on u.id = s.user_id
  join public.valowish_data v on v.user_id = s.user_id
  cross join lateral (select case when s.profile = '' then v.data else coalesce(v.data->'riotProfiles'->s.profile->'data', v.data) end as d) db
  where s.id = share;
$$;
revoke all on function public.vw_share_get(text) from public;
grant execute on function public.vw_share_get(text) to anon, authenticated;
