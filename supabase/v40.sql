-- VALOWISH 40.0. One new small table: the limited drops an admin edited (a few
-- cards a day at most, old days are cleared). Everything else is read live;
-- nothing of anyone's account is copied.

-- 1) The limited drop, editable for everyone.
create table if not exists public.vw_drop_plan (
  day date not null,
  kind text not null check (kind in ('valorant', 'games')),
  items jsonb not null default '[]'::jsonb,
  at timestamptz not null default now(),
  primary key (day, kind)
);
alter table public.vw_drop_plan enable row level security;
revoke all on public.vw_drop_plan from anon, authenticated;

-- What is sold today, and the cards an admin picked (none: the usual drop).
create or replace function public.vw_drop_today(d date)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('sold', public.vw_drop_state(d),
    'plan', coalesce((select jsonb_object_agg(p.kind, p.items) from public.vw_drop_plan p where p.day = d), '{}'::jsonb));
$$;
revoke all on function public.vw_drop_today(date) from public;
grant execute on function public.vw_drop_today(date) to anon, authenticated;

create or replace function public.vw_drop_buy(d date, card text, stock integer)
returns boolean language plpgsql security definer set search_path = '' as $$
declare cur jsonb; n integer := stock; k text := case when card like 'tcg:%' then 'games' else 'valorant' end; plan jsonb;
begin
  if auth.uid() is null then raise exception 'Log in to buy from the limited drop'; end if;
  if d <> (now() at time zone 'utc')::date or char_length(card) not between 3 and 120 then raise exception 'This drop is over'; end if;
  select p.items into plan from public.vw_drop_plan p where p.day = d and p.kind = k;
  if plan is not null then
    -- The stock is the one the admin set, whatever the app says.
    select (x->>'stock')::integer into n from jsonb_array_elements(plan) x where x->>'id' = card limit 1;
    if n is null then raise exception 'This card isn''t in the drop anymore'; end if;
  elsif n is null or n not between 1 and 50 then raise exception 'This drop is over'; end if;
  delete from public.vw_drop where day < d - 1;
  delete from public.vw_drop_plan where day < d - 1;
  insert into public.vw_drop (day) values (d) on conflict (day) do nothing;
  select coalesce(sold->card, '[]'::jsonb) into cur from public.vw_drop where day = d for update;
  if cur ? auth.uid()::text then raise exception 'You already got this one'; end if;
  if jsonb_array_length(cur) >= n then raise exception 'Sold out'; end if;
  update public.vw_drop set sold = jsonb_set(sold, array[card], cur || to_jsonb(auth.uid()::text)) where day = d;
  return true;
end;
$$;
revoke all on function public.vw_drop_buy(date, text, integer) from public, anon;
grant execute on function public.vw_drop_buy(date, text, integer) to authenticated;

-- One day for the admins: the picked cards, and who bought what.
create or replace function public.vw_admin_drop(d date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  return jsonb_build_object(
    'plan', coalesce((select jsonb_object_agg(p.kind, p.items) from public.vw_drop_plan p where p.day = d), '{}'::jsonb),
    'days', coalesce((select jsonb_agg(distinct p.day) from public.vw_drop_plan p where p.day >= (now() at time zone 'utc')::date), '[]'::jsonb),
    'buyers', coalesce((select jsonb_object_agg(e.k, (select coalesce(jsonb_agg(public.vw_uname(u.id::uuid)), '[]'::jsonb) from jsonb_array_elements_text(e.v) u(id)))
                          from public.vw_drop s, jsonb_each(s.sold) e(k, v) where s.day = d), '{}'::jsonb));
end;
$$;
revoke all on function public.vw_admin_drop(date) from public, anon;
grant execute on function public.vw_admin_drop(date) to authenticated;

-- Sets a day's cards; an empty list goes back to the usual drop.
create or replace function public.vw_admin_drop_save(d date, k text, l jsonb)
returns boolean language plpgsql security definer set search_path = '' as $$
declare x jsonb; ids text[] := '{}'; today date := (now() at time zone 'utc')::date;
begin
  perform public.vw_admin_check();
  if k not in ('valorant', 'games') then raise exception 'Unknown drop'; end if;
  if d < today or d > today + 60 then raise exception 'Pick a day from today to 60 days ahead'; end if;
  if l is null or jsonb_typeof(l) <> 'array' or jsonb_array_length(l) = 0 then
    delete from public.vw_drop_plan where day = d and kind = k;
    return true;
  end if;
  if jsonb_array_length(l) > 24 then raise exception 'A drop holds 24 cards at most'; end if;
  for x in select value from jsonb_array_elements(l) loop
    if char_length(coalesce(x->>'id', '')) not between 3 and 120 or (x->>'id' like 'tcg:%') <> (k = 'games') then raise exception 'One of the cards isn''t right'; end if;
    if x->>'id' = any (ids) then raise exception 'A card is in it twice'; end if;
    ids := ids || (x->>'id');
    if coalesce((x->>'stock')::integer, 0) not between 1 and 1000 then raise exception 'Stock goes from 1 to 1,000'; end if;
    if x ? 'price' and (x->>'price')::bigint not between 1 and 1000000000 then raise exception 'That price isn''t right'; end if;
  end loop;
  insert into public.vw_drop_plan (day, kind, items, at)
  values (d, k, (select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', v->>'id', 'stock', (v->>'stock')::integer, 'price', (v->>'price')::bigint))) from jsonb_array_elements(l) v), now())
  on conflict (day, kind) do update set items = excluded.items, at = now();
  return true;
end;
$$;
revoke all on function public.vw_admin_drop_save(date, text, jsonb) from public, anon;
grant execute on function public.vw_admin_drop_save(date, text, jsonb) to authenticated;

-- 2) A sent drop (message, code, prizes) can be edited.
create or replace function public.vw_admin_cast_edit(cast_no bigint, c jsonb)
returns boolean language plpgsql security definer set search_path = '' as $$
declare aud jsonb; id_ uuid;
begin
  perform public.vw_admin_check();
  if trim(coalesce(c->>'title', '')) = '' then raise exception 'Give the drop a title'; end if;
  update public.vw_casts t set title = left(trim(c->>'title'), 80), body = left(coalesce(c->>'body', ''), 2000), code = upper(left(coalesce(c->>'code', ''), 32)),
         reward = coalesce(c->'reward', '{}'::jsonb), expires = nullif(c->>'expires', '')::timestamptz
   where t.id = cast_no returning t.audience into aud;
  if aud is null then raise exception 'This drop is gone'; end if;
  if aud->>'kind' = 'users' then
    for id_ in select a.id from auth.users a join jsonb_array_elements_text(aud->'users') x(n) on a.email = lower(x.n) || '@users.valowish.app' limit 200 loop
      perform public.vw_ping('vwu-' || id_);
    end loop;
  else perform public.vw_ping('vwall'); end if;
  return true;
end;
$$;
revoke all on function public.vw_admin_cast_edit(bigint, jsonb) from public, anon;
grant execute on function public.vw_admin_cast_edit(bigint, jsonb) to authenticated;

-- 3) Users: sorted and filtered, with how many match.
create or replace function public.vw_admin_people(q text default '', sort text default 'joined', only_ text default '', lim integer default 50, off integer default 0)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  return (
    with f as (
      select u.id, u.email, u.created_at, u.last_sign_in_at, v.data,
             coalesce((v.data->'minigames'->>'coins')::numeric, 0)::bigint as coins,
             public.vw_xp(coalesce(v.data, '{}'::jsonb)) as xp,
             public.vw_is_admin(u.id) as adm,
             (select count(*) from jsonb_object_keys(case when jsonb_typeof(v.data->'riotProfiles') = 'object' then v.data->'riotProfiles' else '{}'::jsonb end)) as riots
      from auth.users u left join public.valowish_data v on v.user_id = u.id
      where coalesce(q, '') = '' or u.email ilike '%' || q || '%' or coalesce(v.data->>'name', '') ilike '%' || q || '%'
         or coalesce(v.data->'riotProfiles', '{}'::jsonb)::text ilike '%' || q || '%'
    ), g as (
      select * from f where case only_ when 'admins' then adm when 'riot' then riots > 0 when 'noriot' then riots = 0
        when 'new' then created_at > now() - interval '7 days' when 'away' then coalesce(last_sign_in_at, created_at) < now() - interval '30 days' else true end
    ), p as (
      select *, row_number() over (order by
        case when sort = 'seen' then extract(epoch from coalesce(last_sign_in_at, created_at)) when sort = 'coins' then coins when sort = 'level' then xp when sort = 'name' then 0 else extract(epoch from created_at) end desc,
        email) as n
      from g order by n limit least(greatest(lim, 1), 200) offset greatest(off, 0)
    )
    select jsonb_build_object('n', (select count(*) from g), 'l', coalesce((select jsonb_agg(jsonb_build_object(
      'id', p.id, 'email', p.email, 'username', split_part(p.email, '@', 1), 'joined', p.created_at, 'lastSeen', p.last_sign_in_at,
      'name', p.data->>'name',
      'riot', coalesce((select jsonb_agg(coalesce(r.value->>'riotId', r.key)) from jsonb_each(case when jsonb_typeof(p.data->'riotProfiles') = 'object' then p.data->'riotProfiles' else '{}'::jsonb end) r), '[]'::jsonb),
      'badges', public.vw_badges(p.id), 'admin', p.adm, 'pfp', public.vw_pfp(p.data),
      'bg', nullif(left(coalesce(p.data->>'collectorBg', ''), 80), ''), 'coins', p.coins, 'level', floor(sqrt(p.xp / 4000))::int + 1) order by p.n) from p), '[]'::jsonb)));
end;
$$;
revoke all on function public.vw_admin_people(text, text, text, integer, integer) from public, anon;
grant execute on function public.vw_admin_people(text, text, text, integer, integer) to authenticated;

-- 4) Badges: how many have each one, and who.
create or replace function public.vw_admin_badge_counts()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  return (select coalesce(jsonb_object_agg(b.badge, b.n), '{}'::jsonb) from (select badge, count(*) n from public.vw_user_badges group by badge) b);
end;
$$;
revoke all on function public.vw_admin_badge_counts() from public, anon;
grant execute on function public.vw_admin_badge_counts() to authenticated;

create or replace function public.vw_admin_badge_users(b text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  return (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'u', x.u) order by x.u), '[]'::jsonb)
            from (select u.id, split_part(u.email, '@', 1) as u from public.vw_user_badges k join auth.users u on u.id = k.user_id where k.badge = b limit 500) x);
end;
$$;
revoke all on function public.vw_admin_badge_users(text) from public, anon;
grant execute on function public.vw_admin_badge_users(text) to authenticated;

-- 5) Your friends who have a card, and how many of it. A private profile or a
-- hidden collection isn't counted.
create or replace function public.vw_friends_with(c text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('u', x.u, 'n', x.n) order by x.n desc, x.u), '[]'::jsonb) from (
    select public.vw_uname(v.user_id) as u,
           case when jsonb_typeof(k.d->'cards'->c) = 'number' then (k.d->'cards'->>c)::numeric::int else 0 end as n
      from public.valowish_data v
      cross join lateral (select public.vw_cards_of(v.user_id, v.data, now(), false) as d) k
     where auth.uid() is not null
       and v.user_id in (select case when f.from_id = auth.uid() then f.to_id else f.from_id end
                           from public.vw_friend_requests f where f.accepted and auth.uid() in (f.from_id, f.to_id))
       and v.user_id <> all ((select public.vw_hidden_ids())::uuid[])
       and coalesce((v.data->'share'->>'on')::boolean, true)
       -- Only the accounts that hold it are worked out.
       and v.data::text like '%"' || replace(replace(c, '%', '\%'), '_', '\_') || '"%') x
   where x.n > 0;
$$;
revoke all on function public.vw_friends_with(text) from public, anon;
grant execute on function public.vw_friends_with(text) to authenticated;

-- 6) Someone's place by level.
create or replace function public.vw_level_rank(uname text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('rank', a.rnk, 'total', a.total, 'level', a.best) from public.vw_board_all('level') a where a.username = lower(trim(uname)) limit 1;
$$;
revoke all on function public.vw_level_rank(text) from public;
grant execute on function public.vw_level_rank(text) to anon, authenticated;

select 'ok' as v40;
