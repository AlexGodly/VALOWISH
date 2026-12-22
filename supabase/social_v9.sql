-- VALOWISH 9.0 (website v65): VALOWISH friends with requests (Friends / Incoming / Sent)
-- and a chosen profile picture.
-- Nothing is copied: a request is one tiny row (two user ids, accepted or not), and
-- every name and picture is read live from each user's own synced row. The picture is
-- a Valorant player card id the user picks (data->>'pfp'); without one, the card of
-- their first Riot account on the page is used.

create table if not exists public.vw_friend_requests (
  from_id uuid not null references auth.users(id) on delete cascade,
  to_id uuid not null references auth.users(id) on delete cascade,
  accepted boolean not null default false,
  created_at timestamptz not null default now(),
  primary key (from_id, to_id),
  check (from_id <> to_id)
);
alter table public.vw_friend_requests enable row level security;
drop policy if exists "own requests" on public.vw_friend_requests;
create policy "own requests" on public.vw_friend_requests for select to authenticated
  using (auth.uid() = from_id or auth.uid() = to_id);
create index if not exists vw_friend_requests_to on public.vw_friend_requests (to_id);

-- One user's public card: username, display name (when shared), picture card id.
create or replace function public.vw_user_card(uid uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_strip_nulls(jsonb_build_object(
    'username', split_part(u.email, '@', 1),
    'name', case when coalesce((v.data->'share'->'sections'->>'riotId')::boolean, true) then v.data->>'name' end,
    'pfp', coalesce(nullif(v.data->>'pfp', ''),
      (select l.value->'gear'->>'card' from jsonb_each(coalesce(v.data->'riotLive', '{}'::jsonb)) l limit 1)),
    'page', coalesce((v.data->'share'->>'on')::boolean, false)
  ))
  from auth.users u left join public.valowish_data v on v.user_id = u.id
  where u.id = uid;
$$;
revoke all on function public.vw_user_card(uuid) from public;

create or replace function public.vw_user_id(username text)
returns uuid language sql stable security definer set search_path = '' as $$
  select id from auth.users where email = lower(trim(username)) || '@users.valowish.app' limit 1;
$$;
revoke all on function public.vw_user_id(text) from public;

-- Send a request. If they already asked you, this accepts theirs instead.
create or replace function public.vw_friend_send(username text)
returns text language plpgsql security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
  them uuid := public.vw_user_id(username);
begin
  if me is null then return 'login'; end if;
  if them is null then return 'missing'; end if;
  if them = me then return 'self'; end if;
  if exists (select 1 from public.vw_friend_requests where from_id = them and to_id = me) then
    update public.vw_friend_requests set accepted = true where from_id = them and to_id = me;
    return 'accepted';
  end if;
  if exists (select 1 from public.vw_friend_requests where from_id = me and to_id = them) then return 'sent'; end if;
  if (select count(*) from public.vw_friend_requests where from_id = me and not accepted) >= 200 then return 'limit'; end if;
  insert into public.vw_friend_requests (from_id, to_id) values (me, them);
  return 'sent';
end;
$$;

-- Accept or decline someone's request.
create or replace function public.vw_friend_answer(username text, accept boolean)
returns text language plpgsql security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
  them uuid := public.vw_user_id(username);
begin
  if me is null or them is null then return 'missing'; end if;
  if accept then
    update public.vw_friend_requests set accepted = true where from_id = them and to_id = me;
  else
    delete from public.vw_friend_requests where from_id = them and to_id = me;
  end if;
  return 'ok';
end;
$$;

-- Unfriend, or cancel a sent request.
create or replace function public.vw_friend_remove(username text)
returns text language plpgsql security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
  them uuid := public.vw_user_id(username);
begin
  if me is null or them is null then return 'missing'; end if;
  delete from public.vw_friend_requests where (from_id = me and to_id = them) or (from_id = them and to_id = me);
  return 'ok';
end;
$$;

-- Friends, incoming and sent, each with their live card.
create or replace function public.vw_friends()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
begin
  if me is null then return '{"friends":[],"incoming":[],"sent":[]}'::jsonb; end if;
  return jsonb_build_object(
    'friends', coalesce((select jsonb_agg(public.vw_user_card(case when r.from_id = me then r.to_id else r.from_id end) || jsonb_build_object('since', r.created_at) order by r.created_at desc)
      from public.vw_friend_requests r where r.accepted and (r.from_id = me or r.to_id = me)), '[]'::jsonb),
    'incoming', coalesce((select jsonb_agg(public.vw_user_card(r.from_id) || jsonb_build_object('since', r.created_at) order by r.created_at desc)
      from public.vw_friend_requests r where not r.accepted and r.to_id = me), '[]'::jsonb),
    'sent', coalesce((select jsonb_agg(public.vw_user_card(r.to_id) || jsonb_build_object('since', r.created_at) order by r.created_at desc)
      from public.vw_friend_requests r where not r.accepted and r.from_id = me), '[]'::jsonb)
  );
end;
$$;

revoke all on function public.vw_friend_send(text) from public;
revoke all on function public.vw_friend_answer(text, boolean) from public;
revoke all on function public.vw_friend_remove(text) from public;
revoke all on function public.vw_friends() from public;
grant execute on function public.vw_friend_send(text) to authenticated;
grant execute on function public.vw_friend_answer(text, boolean) to authenticated;
grant execute on function public.vw_friend_remove(text) to authenticated;
grant execute on function public.vw_friends() to authenticated;

-- Search results also show the chosen picture.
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
      'card', coalesce(nullif(v.data->>'pfp', ''), case when coalesce((v.data->'share'->'sections'->>'level')::boolean, true)
                then (select l.value->'gear'->>'card' from jsonb_each(coalesce(v.data->'riotLive', '{}'::jsonb)) l
                      where coalesce((v.data->'share'->'accounts'->>l.key)::boolean, true) limit 1) end),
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
