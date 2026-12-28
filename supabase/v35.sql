-- VALOWISH 35.0: notifications, drops, party invites, pictures.
-- Small on purpose: a delivery still disappears once the app has it, a drop is
-- one row however many people get it, and live updates are empty "look now"
-- pings (Realtime), so nothing is polled and nothing is stored twice.

-- ---------------------------------------------------------------- pings
create or replace function public.vw_ping(topic text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform realtime.send('{}'::jsonb, 'ping', topic, false);
exception when others then null; -- live updates are a bonus, never a reason to fail
end;
$$;
revoke all on function public.vw_ping(text) from public, anon, authenticated;

create or replace function public.vw_ping_row()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_table_name = 'vw_inbox' then perform public.vw_ping('vwu-' || new.user_id);
  else perform public.vw_ping('vwu-' || new.to_user); end if;
  return new;
end;
$$;
revoke all on function public.vw_ping_row() from public, anon, authenticated;
drop trigger if exists vw_inbox_ping on public.vw_inbox;
create trigger vw_inbox_ping after insert on public.vw_inbox for each row execute function public.vw_ping_row();
drop trigger if exists vw_trades_ping on public.vw_trades;
create trigger vw_trades_ping after insert on public.vw_trades for each row execute function public.vw_ping_row();

-- ---------------------------------------------------------------- deliveries
-- What a delivery is about (who, which card, the price). Older apps ignore it.
alter table public.vw_inbox add column if not exists info jsonb;
do $$ begin
  alter table public.vw_inbox add constraint vw_inbox_info_size check (info is null or octet_length(info::text) <= 8000);
exception when duplicate_object then null; end $$;

create or replace function public.vw_inbox_take()
returns jsonb language sql security definer set search_path = '' as $$
  with d as (delete from public.vw_inbox where user_id = auth.uid() returning coins, cards, note, info, created_at)
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('coins', coins, 'cards', cards, 'note', note, 'info', info, 'at', created_at)) order by created_at), '[]'::jsonb) from d;
$$;
revoke all on function public.vw_inbox_take() from public, anon;
grant execute on function public.vw_inbox_take() to authenticated;

create or replace function public.vw_market_buy(listing uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare m public.vw_market; w date := date_trunc('week', now())::date;
begin
  if auth.uid() is null then raise exception 'Log in to buy from other players'; end if;
  delete from public.vw_market where id = listing and seller <> auth.uid() returning * into m;
  if m.id is null then raise exception 'Someone else bought it first, or it was taken off the market'; end if;
  insert into public.vw_inbox (user_id, coins, note, info) values (m.seller, m.price, left('Sold ' || coalesce(nullif(m.name, ''), 'a card') || ' to @' || public.vw_uname(auth.uid()), 120),
    jsonb_build_object('t', 'sold', 'card', m.card, 'name', m.name, 'price', m.price, 'from', public.vw_uname(auth.uid())));
  insert into public.vw_market_sales (card, price) values (m.card, m.price);
  delete from public.vw_market_sales where card = m.card and id not in (select id from public.vw_market_sales where card = m.card order by at desc limit 20);
  insert into public.vw_market_people (user_id, sold, earned, wk, sold_w, earned_w) values (m.seller, 1, m.price, w, 1, m.price)
  on conflict (user_id) do update set
    sold = public.vw_market_people.sold + 1,
    earned = public.vw_market_people.earned + m.price,
    sold_w = case when public.vw_market_people.wk = w then public.vw_market_people.sold_w + 1 else 1 end,
    earned_w = case when public.vw_market_people.wk = w then public.vw_market_people.earned_w + m.price else m.price end,
    wk = w;
  insert into public.vw_market_people (user_id, bought, spent) values (auth.uid(), 1, m.price)
  on conflict (user_id) do update set bought = public.vw_market_people.bought + 1, spent = public.vw_market_people.spent + m.price;
  delete from public.vw_market_history where at < now() - interval '30 days';
  insert into public.vw_market_history (buyer, seller, card, name, price) values (auth.uid(), m.seller, m.card, coalesce(m.name, ''), m.price);
  if (select count(*) from public.vw_market_live) >= 20 then delete from public.vw_market_live; end if;
  insert into public.vw_market_live (buyer, seller, card, name, price) values (auth.uid(), m.seller, m.card, coalesce(m.name, ''), m.price);
  return jsonb_build_object('card', m.card, 'price', m.price, 'seller', public.vw_uname(m.seller));
end;
$$;

create or replace function public.vw_trade_decline(trade uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare t public.vw_trades;
begin
  delete from public.vw_trades where id = trade and to_user = auth.uid() returning * into t;
  if t.id is null then return false; end if;
  insert into public.vw_inbox (user_id, cards, coins, note, info) values (t.from_user, t.give, t.give_coins, left('@' || public.vw_uname(auth.uid()) || ' said no to your trade', 120),
    jsonb_build_object('t', 'trade_no', 'from', public.vw_uname(auth.uid())));
  return true;
end;
$$;

create or replace function public.vw_trade_accept(trade uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.vw_trades;
begin
  delete from public.vw_trades where id = trade and to_user = auth.uid() returning * into t;
  if t.id is null then raise exception 'This trade isn''t there anymore'; end if;
  insert into public.vw_inbox (user_id, cards, coins, note, info) values (t.from_user, t.want, t.want_coins, left('@' || public.vw_uname(auth.uid()) || ' accepted your trade', 120),
    jsonb_build_object('t', 'trade_yes', 'from', public.vw_uname(auth.uid()), 'gave', case when octet_length(t.give::text) <= 6000 then t.give else '[]'::jsonb end, 'gaveCoins', t.give_coins));
  return jsonb_build_object('cards', t.give, 'coins', t.give_coins);
end;
$$;

create or replace function public.vw_gift2(to_name text, coins integer, cards jsonb, note text default '', tokens jsonb default '{}'::jsonb)
returns boolean language plpgsql security definer set search_path = '' as $$
declare t uuid; k text; n integer; list text := ''; toks jsonb := '{}'::jsonb;
begin
  if auth.uid() is null then raise exception 'Log in to send gifts'; end if;
  select id into t from auth.users where email = lower(trim(to_name)) || '@users.valowish.app';
  if t is null or t = auth.uid() then raise exception 'That collector wasn''t found'; end if;
  if coalesce(jsonb_typeof(tokens), '') <> 'object' then raise exception 'That gift isn''t valid'; end if;
  foreach k in array array['luck', 'pirate', 'rare', 'free', 'keys', 'tickets'] loop
    if tokens ? k then
      if coalesce(tokens->>k, '') !~ '^[0-9]{1,3}$' then raise exception 'Up to 999 of each token at once'; end if;
      n := (tokens->>k)::integer;
      if n > 0 then
        list := list || case when list = '' then '' else ',' end || k || ':' || n;
        toks := toks || jsonb_build_object(k, n);
      end if;
    end if;
  end loop;
  if coins < 0 or coins > 100000000 or not public.vw_cardlist(cards) or (coins = 0 and jsonb_array_length(cards) = 0 and list = '') then
    raise exception 'Send WishCoins, tokens or up to 50 cards';
  end if;
  if (select count(*) from public.vw_inbox where user_id = t) >= 500 then raise exception '@% has too many deliveries waiting; try later', to_name; end if;
  insert into public.vw_inbox (user_id, coins, cards, note, info)
  values (t, coins, cards, left('Gift from @' || public.vw_uname(auth.uid()) || case when list = '' then '' else ' [tokens ' || list || ']' end
    || case when coalesce(note, '') = '' then '' else ': ' || left(note, 60) end, 120),
    jsonb_build_object('t', 'gift', 'from', public.vw_uname(auth.uid()), 'tokens', toks, 'msg', left(coalesce(note, ''), 200)));
  return true;
end;
$$;

-- ---------------------------------------------------------------- party invites
create or replace function public.vw_party_invite(to_name text, room text, game text, title text, fee integer)
returns text language plpgsql security definer set search_path = '' as $$
declare t uuid; me text;
begin
  if auth.uid() is null then return 'login'; end if;
  select id into t from auth.users where email = lower(trim(to_name)) || '@users.valowish.app';
  if t is null then return 'missing'; end if;
  if t = auth.uid() then return 'self'; end if;
  if room !~ '^[A-Z0-9]{6}$' or char_length(game) > 40 or char_length(title) > 60 or fee < 0 or fee > 10000000 then return 'bad'; end if;
  me := public.vw_uname(auth.uid());
  -- A newer invite replaces the last one from the same person.
  delete from public.vw_inbox where user_id = t and info->>'t' = 'party' and info->>'from' = me;
  if (select count(*) from public.vw_inbox where user_id = t and info->>'t' = 'party') >= 20 then return 'busy'; end if;
  insert into public.vw_inbox (user_id, note, info) values (t, left('@' || me || ' invited you to a party', 120),
    jsonb_build_object('t', 'party', 'from', me, 'code', room, 'game', game, 'title', title, 'fee', fee));
  return 'sent';
end;
$$;
revoke all on function public.vw_party_invite(text, text, text, text, integer) from public, anon;
grant execute on function public.vw_party_invite(text, text, text, text, integer) to authenticated;

create or replace function public.vw_party_decline(to_name text, room text)
returns void language plpgsql security definer set search_path = '' as $$
declare t uuid;
begin
  if auth.uid() is null or room !~ '^[A-Z0-9]{6}$' then return; end if;
  select id into t from auth.users where email = lower(trim(to_name)) || '@users.valowish.app';
  if t is null or t = auth.uid() then return; end if;
  delete from public.vw_inbox where user_id = t and info->>'t' = 'party_no' and info->>'from' = public.vw_uname(auth.uid());
  if (select count(*) from public.vw_inbox where user_id = t) >= 500 then return; end if;
  insert into public.vw_inbox (user_id, note, info) values (t, left('@' || public.vw_uname(auth.uid()) || ' can''t join your party', 120),
    jsonb_build_object('t', 'party_no', 'from', public.vw_uname(auth.uid()), 'code', room));
end;
$$;
revoke all on function public.vw_party_decline(text, text) from public, anon;
grant execute on function public.vw_party_decline(text, text) to authenticated;

-- ---------------------------------------------------------------- drops
create table if not exists public.vw_casts (
  id bigint generated always as identity primary key,
  title text not null check (char_length(title) between 1 and 80),
  body text not null default '' check (char_length(body) <= 2000),
  code text not null default '' check (char_length(code) <= 32),
  reward jsonb not null default '{}'::jsonb check (octet_length(reward::text) <= 30000),
  audience jsonb not null default '{"kind":"all"}'::jsonb check (octet_length(audience::text) <= 30000),
  expires timestamptz,
  created_at timestamptz not null default now()
);
create table if not exists public.vw_cast_claims (
  cast_id bigint not null references public.vw_casts(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  at timestamptz not null default now(),
  primary key (cast_id, user_id)
);
alter table public.vw_casts enable row level security;
alter table public.vw_cast_claims enable row level security;
revoke all on public.vw_casts, public.vw_cast_claims from anon, authenticated;

create or replace function public.vw_cast_for(aud jsonb, uid uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select case aud->>'kind'
    when 'all' then true
    when 'users' then coalesce(aud->'users', '[]'::jsonb) ? public.vw_uname(uid)
    when 'badges' then exists (select 1 from public.vw_user_badges b where b.user_id = uid and coalesce(aud->'badges', '[]'::jsonb) ? b.badge)
    else false end;
$$;
revoke all on function public.vw_cast_for(jsonb, uuid) from public, anon, authenticated;

create or replace function public.vw_casts_mine()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(x order by (x->>'id')::bigint desc), '[]'::jsonb) from (
    select jsonb_strip_nulls(jsonb_build_object('id', c.id, 'title', c.title, 'body', nullif(c.body, ''), 'code', nullif(c.code, ''),
      'reward', case when c.reward = '{}'::jsonb then null else c.reward end, 'expires', c.expires, 'at', c.created_at,
      'claimed', exists (select 1 from public.vw_cast_claims k where k.cast_id = c.id and k.user_id = auth.uid()))) x
    from public.vw_casts c
    where auth.uid() is not null and c.created_at > now() - interval '60 days' and public.vw_cast_for(c.audience, auth.uid())
    order by c.id desc limit 40) s;
$$;
revoke all on function public.vw_casts_mine() from public, anon;
grant execute on function public.vw_casts_mine() to authenticated;

create or replace function public.vw_cast_claim(cast_no bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.vw_casts;
begin
  if auth.uid() is null then raise exception 'Log in to claim it'; end if;
  select * into c from public.vw_casts where id = cast_no;
  if c.id is null or not public.vw_cast_for(c.audience, auth.uid()) then raise exception 'This drop isn''t there anymore'; end if;
  if c.expires is not null and c.expires < now() then raise exception 'This drop has ended'; end if;
  if c.reward = '{}'::jsonb then raise exception 'There is nothing to claim in this drop'; end if;
  insert into public.vw_cast_claims (cast_id, user_id) values (c.id, auth.uid()) on conflict do nothing;
  if not found then raise exception 'You already claimed this drop'; end if;
  insert into public.vw_user_badges (user_id, badge)
    select auth.uid(), b from jsonb_array_elements_text(case when jsonb_typeof(c.reward->'badges') = 'array' then c.reward->'badges' else '[]'::jsonb end) b
    where exists (select 1 from public.vw_badge_defs d where d.id = b)
    on conflict do nothing;
  return c.reward;
end;
$$;
revoke all on function public.vw_cast_claim(bigint) from public, anon;
grant execute on function public.vw_cast_claim(bigint) to authenticated;

create or replace function public.vw_admin_cast_save(c jsonb)
returns bigint language plpgsql security definer set search_path = '' as $$
declare r bigint; aud jsonb := coalesce(c->'audience', '{"kind":"all"}'::jsonb); u text; id_ uuid; missing text := '';
begin
  perform public.vw_admin_check();
  if aud->>'kind' = 'users' then
    for u in select jsonb_array_elements_text(coalesce(aud->'users', '[]'::jsonb)) loop
      if not exists (select 1 from auth.users where email = lower(u) || '@users.valowish.app') then missing := missing || ' @' || u; end if;
    end loop;
    if missing <> '' then raise exception 'No VALOWISH user is called%', missing; end if;
    if jsonb_array_length(coalesce(aud->'users', '[]'::jsonb)) = 0 then raise exception 'Pick at least one user'; end if;
  elsif aud->>'kind' = 'badges' and jsonb_array_length(coalesce(aud->'badges', '[]'::jsonb)) = 0 then raise exception 'Pick at least one badge';
  end if;
  insert into public.vw_casts (title, body, code, reward, audience, expires)
  values (left(trim(c->>'title'), 80), left(coalesce(c->>'body', ''), 2000), upper(left(coalesce(c->>'code', ''), 32)), coalesce(c->'reward', '{}'::jsonb), aud, nullif(c->>'expires', '')::timestamptz)
  returning id into r;
  if aud->>'kind' = 'users' then
    for id_ in select a.id from auth.users a join jsonb_array_elements_text(aud->'users') x(n) on a.email = lower(x.n) || '@users.valowish.app' limit 200 loop
      perform public.vw_ping('vwu-' || id_);
    end loop;
  else perform public.vw_ping('vwall'); end if;
  return r;
end;
$$;
revoke all on function public.vw_admin_cast_save(jsonb) from public, anon;
grant execute on function public.vw_admin_cast_save(jsonb) to authenticated;

create or replace function public.vw_admin_casts()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  return (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
    select jsonb_build_object('id', c.id, 'title', c.title, 'body', c.body, 'code', c.code, 'reward', c.reward, 'audience', c.audience, 'expires', c.expires, 'at', c.created_at,
      'claims', (select count(*) from public.vw_cast_claims k where k.cast_id = c.id),
      'reach', case c.audience->>'kind' when 'all' then (select count(*) from auth.users u where u.email like '%@users.valowish.app')
        when 'users' then jsonb_array_length(c.audience->'users')
        else (select count(distinct b.user_id) from public.vw_user_badges b where c.audience->'badges' ? b.badge) end) x
    from public.vw_casts c order by c.id desc limit 100) s);
end;
$$;
revoke all on function public.vw_admin_casts() from public, anon;
grant execute on function public.vw_admin_casts() to authenticated;

create or replace function public.vw_admin_cast_delete(cast_no bigint)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  delete from public.vw_casts where id = cast_no;
end;
$$;
revoke all on function public.vw_admin_cast_delete(bigint) from public, anon;
grant execute on function public.vw_admin_cast_delete(bigint) to authenticated;

-- ---------------------------------------------------------------- pictures
-- Your VALOWISH picture, then your collector one, then your Riot card. With
-- "follow my collector profile" on, the collector one comes first.
create or replace function public.vw_pfp(d jsonb)
returns text language sql immutable set search_path = '' as $$
  select coalesce(
    case when coalesce(d->>'vwFollow', '') = 'true' then nullif(left(lower(d->>'collectorPfp'), 120), '') end,
    nullif(left(lower(d->>'pfp'), 120), ''),
    nullif(left(lower(d->>'collectorPfp'), 120), ''),
    (select nullif(lower(coalesce(nullif(p.value->'identity'->>'card', ''), p.value->'data'->'gearSnapshot'->>'card', d->'riotLive'->p.key->'gear'->>'card')), '')
       from jsonb_each(case when jsonb_typeof(d->'riotProfiles') = 'object' then d->'riotProfiles' else '{}'::jsonb end) p
       left join lateral (select o.n from jsonb_array_elements_text(case when jsonb_typeof(d->'riotOrder') = 'array' then d->'riotOrder' else '[]'::jsonb end) with ordinality o(id, n) where o.id = p.key) ord on true
      where nullif(coalesce(nullif(p.value->'identity'->>'card', ''), p.value->'data'->'gearSnapshot'->>'card', d->'riotLive'->p.key->'gear'->>'card'), '') is not null
      order by ord.n nulls last, p.key limit 1),
    (select nullif(lower(l.value->'gear'->>'card'), '') from jsonb_each(case when jsonb_typeof(d->'riotLive') = 'object' then d->'riotLive' else '{}'::jsonb end) l
      where nullif(l.value->'gear'->>'card', '') is not null limit 1));
$$;
revoke all on function public.vw_pfp(jsonb) from public, anon, authenticated;

-- The VALOWISH background (its own one, else the collector one).
create or replace function public.vw_bg(d jsonb)
returns text language sql immutable set search_path = '' as $$
  select coalesce(case when coalesce(d->>'vwFollow', '') <> 'true' then nullif(left(d->>'vwBg', 80), '') end, nullif(left(d->>'collectorBg', 80), ''));
$$;
revoke all on function public.vw_bg(jsonb) from public, anon, authenticated;

create or replace function public.vw_user_card(uid uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_strip_nulls(jsonb_build_object(
    'username', split_part(u.email, '@', 1),
    'name', case when coalesce((v.data->'share'->'sections'->>'riotId')::boolean, true) then v.data->>'name' end,
    'pfp', public.vw_pfp(v.data),
    'bg', public.vw_bg(v.data),
    'page', coalesce((v.data->'share'->>'on')::boolean, false),
    'joined', u.created_at,
    'badges', public.vw_badges(u.id)
  ))
  from auth.users u left join public.valowish_data v on v.user_id = u.id
  where u.id = uid;
$$;
revoke all on function public.vw_user_card(uuid) from public, anon, authenticated;

-- One person, for the "which profile?" choice: only what they already show.
create or replace function public.vw_person(uname text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select public.vw_user_card(u.id) || jsonb_build_object(
    'byName', coalesce((v.data->'share'->>'byName')::boolean, false),
    'collector', (v.data ? 'minigames' or v.data ? 'cardBook') and not coalesce((public.vw_cb(v.data)->>'private')::boolean, false),
    'riots', public.vw_collector_riots(split_part(u.email, '@', 1)))
  from auth.users u join public.valowish_data v on v.user_id = u.id
  where uname is not null and u.email = lower(trim(uname)) || '@users.valowish.app';
$$;
revoke all on function public.vw_person(text) from public;
grant execute on function public.vw_person(text) to anon, authenticated;

-- Which cards are used as backgrounds (no names), so the website can keep an
-- HD copy of exactly those.
create or replace function public.vw_backgrounds()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(distinct x.id), '[]'::jsonb) from (
    select split_part(d.data->>k.k, '@', 1) as id from public.valowish_data d cross join (values ('collectorBg'), ('vwBg')) k(k)
    where coalesce(d.data->>k.k, '') <> '' limit 5000) x where x.id ~ '^[a-z0-9:._-]{3,90}$';
$$;
revoke all on function public.vw_backgrounds() from public;
grant execute on function public.vw_backgrounds() to anon, authenticated;

select 'ok' as v35;
