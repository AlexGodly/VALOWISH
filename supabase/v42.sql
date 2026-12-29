-- VALOWISH 42.0: sets of unique codes, a user's name, suspending, what admins
-- did, what's going on, listings on the market, and accessories, the battle
-- pass and checkpoints on profiles. Nothing here copies anyone's data.

-- ------------------------------------------------ what admins did (the last 300)
create table if not exists public.vw_admin_log (
  id bigint generated always as identity primary key,
  by_ uuid not null references auth.users(id) on delete cascade,
  what text not null check (char_length(what) <= 200),
  at timestamptz not null default now()
);
alter table public.vw_admin_log enable row level security;
revoke all on public.vw_admin_log from anon, authenticated;

create or replace function public.vw_admin_note(what text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  insert into public.vw_admin_log (by_, what) values (auth.uid(), left(what, 200));
  delete from public.vw_admin_log where id <= (select max(id) from public.vw_admin_log) - 300;
end;
$$;
revoke all on function public.vw_admin_note(text) from public, anon, authenticated;

create or replace function public.vw_admin_logs()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  return (select coalesce(jsonb_agg(jsonb_build_object('by', split_part(u.email, '@', 1), 'what', l.what, 'at', l.at) order by l.id desc), '[]'::jsonb)
    from public.vw_admin_log l join auth.users u on u.id = l.by_);
end;
$$;

-- ------------------------------------------------ sets of unique codes
create table if not exists public.vw_code_sets (
  id bigint generated always as identity primary key,
  name text not null check (char_length(name) between 1 and 60),
  prefix text not null default '' check (prefix ~ '^[A-Z0-9]{0,8}$'),
  reward jsonb not null default '{}'::jsonb,
  expires timestamptz,
  each_ integer not null default 1 check (each_ >= 0),
  note text not null default '' check (char_length(note) <= 120),
  off_ boolean not null default false,
  created_at timestamptz not null default now()
);
alter table public.vw_code_sets enable row level security;
revoke all on public.vw_code_sets from anon, authenticated;
-- The prize is kept once, in the set: a code of a set is only its letters.
alter table public.vw_codes add column if not exists set_id bigint references public.vw_code_sets(id) on delete cascade;
create index if not exists vw_codes_set on public.vw_codes (set_id) where set_id is not null;

create or replace function public.vw_code_make(set_no bigint, n integer)
returns integer language plpgsql volatile security definer set search_path = '' as $$
declare
  abc constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  pre text; made integer := 0; k text; b bytea; i integer; tries integer := 0; hit integer;
begin
  select case when prefix = '' then '' else prefix || '-' end into pre from public.vw_code_sets where id = set_no;
  while made < n and tries < n * 3 + 20 loop
    tries := tries + 1;
    b := decode(replace(gen_random_uuid()::text, '-', ''), 'hex');
    k := '';
    for i in 0..7 loop
      if i = 4 then k := k || '-'; end if;
      k := k || substr(abc, (get_byte(b, case when i < 6 then i else i + 3 end) & 31) + 1, 1);
    end loop;
    insert into public.vw_codes (code, reward, max_uses, note, set_id) values (pre || k, '{}'::jsonb, 1, '', set_no) on conflict (code) do nothing;
    get diagnostics hit = row_count;
    made := made + hit;
  end loop;
  return made;
end;
$$;
revoke all on function public.vw_code_make(bigint, integer) from public, anon, authenticated;

-- A new set (with n codes), or changes to one that is there.
create or replace function public.vw_admin_set_save(b jsonb)
returns bigint language plpgsql security definer set search_path = '' as $$
declare r bigint := (b->>'id')::bigint; n integer := coalesce((b->>'n')::integer, 0); nm text := left(trim(coalesce(b->>'name', '')), 60);
begin
  perform public.vw_admin_check();
  if nm = '' then raise exception 'Give the set a name'; end if;
  if r is null then
    if n < 1 or n > 1000 then raise exception 'A set has 1 to 1,000 codes'; end if;
    if (select count(*) from public.vw_codes where set_id is not null) + n > 20000 then raise exception 'There are 20,000 codes already. Delete an old set first'; end if;
    insert into public.vw_code_sets (name, prefix, reward, expires, each_, note)
    values (nm, upper(coalesce(b->>'prefix', '')), coalesce(b->'reward', '{}'::jsonb), nullif(b->>'expires', '')::timestamptz, greatest(coalesce((b->>'each')::integer, 1), 0), left(coalesce(b->>'note', ''), 120))
    returning id into r;
    perform public.vw_code_make(r, n);
    perform public.vw_admin_note('Made ' || n || ' codes: ' || nm);
  else
    update public.vw_code_sets set name = nm, reward = coalesce(b->'reward', reward), expires = nullif(b->>'expires', '')::timestamptz,
      each_ = greatest(coalesce((b->>'each')::integer, 1), 0), note = left(coalesce(b->>'note', ''), 120), off_ = coalesce((b->>'off')::boolean, off_)
    where id = r;
    if not found then raise exception 'That set is gone'; end if;
    perform public.vw_admin_note('Changed the code set ' || nm);
  end if;
  return r;
end;
$$;

create or replace function public.vw_admin_set_more(set_no bigint, n integer)
returns integer language plpgsql security definer set search_path = '' as $$
declare nm text;
begin
  perform public.vw_admin_check();
  select name into nm from public.vw_code_sets where id = set_no;
  if nm is null then raise exception 'That set is gone'; end if;
  if n < 1 or (select count(*) from public.vw_codes where set_id = set_no) + n > 1000 then raise exception 'A set has up to 1,000 codes'; end if;
  if (select count(*) from public.vw_codes where set_id is not null) + n > 20000 then raise exception 'There are 20,000 codes already. Delete an old set first'; end if;
  perform public.vw_admin_note('Added ' || n || ' codes to ' || nm);
  return public.vw_code_make(set_no, n);
end;
$$;

create or replace function public.vw_admin_sets()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  return (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'prefix', s.prefix, 'reward', s.reward, 'expires', s.expires, 'each', s.each_,
      'note', s.note, 'off', s.off_, 'at', s.created_at, 'n', coalesce(c.n, 0), 'used', coalesce(c.used, 0)) order by s.id desc), '[]'::jsonb)
    from public.vw_code_sets s left join (select set_id, count(*) n, count(*) filter (where uses > 0) used from public.vw_codes where set_id is not null group by set_id) c on c.set_id = s.id);
end;
$$;

-- Every code of a set: [code] still free, [code, who, when] redeemed.
create or replace function public.vw_admin_set_codes(set_no bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  return (select coalesce(jsonb_agg(case when u.user_id is null then jsonb_build_array(c.code) else jsonb_build_array(c.code, split_part(a.email, '@', 1), u.at) end order by u.at desc nulls last, c.code), '[]'::jsonb)
    from public.vw_codes c left join public.vw_code_uses u on u.code = c.code left join auth.users a on a.id = u.user_id where c.set_id = set_no);
end;
$$;

create or replace function public.vw_admin_set_delete(set_no bigint)
returns boolean language plpgsql security definer set search_path = '' as $$
declare nm text;
begin
  perform public.vw_admin_check();
  delete from public.vw_code_sets where id = set_no returning name into nm;
  if nm is null then return false; end if;
  perform public.vw_admin_note('Deleted the code set ' || nm);
  return true;
end;
$$;

-- Gift codes on their own stay in their own list.
create or replace function public.vw_admin_codes()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  return (select coalesce(jsonb_agg(jsonb_build_object('code', code, 'reward', reward, 'max_uses', max_uses, 'uses', uses, 'expires', expires, 'note', note, 'at', created_at) order by created_at desc), '[]'::jsonb)
    from public.vw_codes where set_id is null);
end;
$$;

create or replace function public.vw_redeem(code text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.vw_codes; st public.vw_code_sets; prize jsonb; k text := upper(trim(code));
begin
  if auth.uid() is null then raise exception 'Log in to redeem a code'; end if;
  select * into c from public.vw_codes where vw_codes.code = k for update;
  if c.code is null then raise exception 'That code doesn''t exist'; end if;
  prize := c.reward;
  if c.set_id is not null then
    -- Two of the same person's codes at once wait for each other here.
    perform pg_advisory_xact_lock(hashtext('vwset' || c.set_id || auth.uid()));
    select * into st from public.vw_code_sets where id = c.set_id;
    prize := st.reward;
    c.expires := st.expires;
    if st.off_ then raise exception 'That code isn''t working right now'; end if;
  end if;
  if c.expires is not null and c.expires < now() then raise exception 'That code has expired'; end if;
  if exists (select 1 from public.vw_code_uses u where u.code = k and u.user_id = auth.uid()) then raise exception 'You already redeemed that code'; end if;
  if c.max_uses > 0 and c.uses >= c.max_uses then raise exception 'That code has been used up'; end if;
  if st.id is not null and st.each_ > 0
    and (select count(*) from public.vw_code_uses u join public.vw_codes x on x.code = u.code where x.set_id = st.id and u.user_id = auth.uid()) >= st.each_ then
    raise exception 'You already redeemed % of these codes, the most one person can', case when st.each_ = 1 then 'one' else st.each_::text end;
  end if;
  insert into public.vw_code_uses (code, user_id) values (k, auth.uid());
  update public.vw_codes set uses = uses + 1 where vw_codes.code = k;
  insert into public.vw_user_badges (user_id, badge)
    select auth.uid(), b from jsonb_array_elements_text(case when jsonb_typeof(prize->'badges') = 'array' then prize->'badges' else '[]'::jsonb end) b
    where exists (select 1 from public.vw_badge_defs d where d.id = b)
    on conflict do nothing;
  return prize;
end;
$$;

-- ------------------------------------------------ users
-- The name people see (the username is what they log in with).
create or replace function public.vw_admin_set_name(target uuid, name_ text)
returns text language plpgsql security definer set search_path = '' as $$
declare n text := left(trim(regexp_replace(coalesce(name_, ''), '[[:cntrl:]\u200b-\u200f\u202a-\u202e\u2060-\u206f]+', '', 'g')), 24);
begin
  perform public.vw_admin_check();
  update public.valowish_data set data = data || jsonb_build_object('name', n) where user_id = target;
  if not found then raise exception 'They haven''t opened VALOWISH with this account yet'; end if;
  delete from public.vw_inbox where user_id = target and note like '@admin:set name=%';
  insert into public.vw_inbox (user_id, note) values (target, '@admin:set name=' || n);
  perform public.vw_admin_note('Named @' || public.vw_uname(target) || case when n = '' then ' nothing' else ' "' || n || '"' end);
  return n;
end;
$$;

-- Suspended: can't log in until then. 0 days lifts it. Signed out either way.
create or replace function public.vw_admin_suspend(target uuid, days integer)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  if days > 0 and (target = auth.uid() or public.vw_is_admin(target)) then raise exception 'Admins can''t be suspended. Remove them as admin first'; end if;
  update auth.users set banned_until = case when days > 0 then now() + make_interval(days => least(days, 36500)) end where id = target;
  if days > 0 then delete from auth.sessions where user_id = target; end if;
  perform public.vw_admin_note(case when days > 0 then 'Suspended @' || public.vw_uname(target) || case when days > 3650 then ' for good' else ' for ' || days || ' days' end else 'Let @' || public.vw_uname(target) || ' back in' end);
  return true;
end;
$$;

create or replace function public.vw_admin_sign_out(target uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  delete from auth.sessions where user_id = target;
  perform public.vw_admin_note('Signed @' || public.vw_uname(target) || ' out everywhere');
  return true;
end;
$$;

-- ------------------------------------------------ what's going on
create or replace function public.vw_admin_feed()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  return (select coalesce(jsonb_agg(to_jsonb(x) order by x.at desc), '[]'::jsonb) from (
    select * from (
      (select 'join' as k, split_part(email, '@', 1) as u, '' as t, null::integer as n, created_at as at from auth.users order by created_at desc limit 40)
      union all (select 'code', split_part(a.email, '@', 1), u.code, null, u.at from public.vw_code_uses u join auth.users a on a.id = u.user_id order by u.at desc limit 40)
      union all (select 'badge', split_part(a.email, '@', 1), b.badge, null, b.given_at from public.vw_user_badges b join auth.users a on a.id = b.user_id order by b.given_at desc limit 40)
      union all (select 'claim', split_part(a.email, '@', 1), c.title, null, x.at from public.vw_cast_claims x join public.vw_casts c on c.id = x.cast_id join auth.users a on a.id = x.user_id order by x.at desc limit 40)
      union all (select 'sale', split_part(a.email, '@', 1), m.name, m.price, m.at from public.vw_market_live m join auth.users a on a.id = m.buyer order by m.at desc limit 40)
      union all (select 'list', split_part(a.email, '@', 1), m.name, m.price, m.created_at from public.vw_market m join auth.users a on a.id = m.seller order by m.created_at desc limit 40)
    ) y order by at desc limit 90) x);
end;
$$;

-- WishCoins and the market, worked out when an admin looks.
create or replace function public.vw_admin_coins()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  return (with p as (
      select v.user_id, greatest(coalesce((v.data->'minigames'->>'coins')::numeric, 0), 0)::bigint as c from public.valowish_data v
    ), h as (select user_id, c from p where c > 0 order by c desc limit 10)
    select jsonb_build_object(
      'total', (select coalesce(sum(c), 0) from p), 'holders', (select count(*) from p where c > 0),
      'half', (select coalesce(percentile_disc(0.5) within group (order by c), 0) from p where c > 0),
      'top', (select coalesce(jsonb_agg(jsonb_build_object('u', public.vw_uname(h.user_id), 'c', h.c) order by h.c desc), '[]'::jsonb) from h),
      'listed', (select count(*) from public.vw_market), 'asked', (select coalesce(sum(price::bigint), 0) from public.vw_market),
      'sales', (select count(*) from public.vw_market_sales where at > now() - interval '7 days'),
      'moved', (select coalesce(sum(price::bigint), 0) from public.vw_market_sales where at > now() - interval '7 days'),
      'days', (select jsonb_agg(coalesce(s.n, 0) order by d.d) from generate_series(current_date - 13, current_date, interval '1 day') d(d)
               left join (select at::date as dd, count(*) n from public.vw_market_sales where at > current_date - 14 group by 1) s on s.dd = d.d::date)));
end;
$$;

create or replace function public.vw_admin_listings(q text default '', sort text default 'new', lim integer default 40, off integer default 0)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  return (with f as (
      select m.*, split_part(a.email, '@', 1) as who from public.vw_market m join auth.users a on a.id = m.seller
      where coalesce(q, '') = '' or m.name ilike '%' || q || '%' or a.email ilike q || '%'
    ), p as (
      select *, row_number() over (order by case when sort = 'price' then price::numeric when sort = 'cheap' then -price::numeric else extract(epoch from created_at) end desc, id) as n
      from f order by n limit least(greatest(lim, 1), 100) offset greatest(off, 0)
    )
    select jsonb_build_object('n', (select count(*) from f), 'l', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'card', card, 'name', name, 'price', price, 'u', who, 'at', created_at) order by p.n) from p), '[]'::jsonb)));
end;
$$;

-- Takes a listing down: the card goes back to its seller as a delivery.
create or replace function public.vw_admin_unlist(listing uuid, why text default '')
returns boolean language plpgsql security definer set search_path = '' as $$
declare m public.vw_market; me text := public.vw_uname(auth.uid()); msg text;
begin
  perform public.vw_admin_check();
  delete from public.vw_market where id = listing returning * into m;
  if m.id is null then raise exception 'That listing is gone already'; end if;
  msg := 'Your listing was taken down, here is your card back.' || case when trim(coalesce(why, '')) = '' then '' else ' ' || left(trim(why), 120) end;
  insert into public.vw_inbox (user_id, coins, cards, note, info) values (m.seller, 0, jsonb_build_array(m.card), left('Gift from @' || me || ': ' || msg, 120),
    jsonb_build_object('t', 'gift', 'from', me, 'tokens', '{}'::jsonb, 'msg', msg));
  perform public.vw_admin_note('Took down ' || m.name || ' by @' || public.vw_uname(m.seller));
  return true;
end;
$$;

create or replace function public.vw_admin_stats()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  return jsonb_build_object(
    'users', (select count(*) from auth.users),
    'new7', (select count(*) from auth.users where created_at > now() - interval '7 days'),
    'new7b', (select count(*) from auth.users where created_at > now() - interval '14 days' and created_at <= now() - interval '7 days'),
    'active7', (select count(*) from auth.users where last_sign_in_at > now() - interval '7 days'),
    'saved1', (select count(*) from public.valowish_data where updated_at > now() - interval '1 day'),
    'joins', (select jsonb_agg(coalesce(s.n, 0) order by d.d) from generate_series(current_date - 29, current_date, interval '1 day') d(d)
              left join (select created_at::date as dd, count(*) n from auth.users where created_at > current_date - 30 group by 1) s on s.dd = d.d::date),
    'riot', (select count(*) from public.valowish_data v, jsonb_each(case when jsonb_typeof(v.data->'riotProfiles') = 'object' then v.data->'riotProfiles' else '{}'::jsonb end)),
    'admins', (select count(*) from public.vw_admins) + 1,
    'codes', (select count(*) from public.vw_codes where set_id is null),
    'sets', (select count(*) from public.vw_code_sets),
    'setcodes', (select count(*) from public.vw_codes where set_id is not null),
    'redeems', (select count(*) from public.vw_code_uses),
    'badges', (select count(*) from public.vw_badge_defs),
    'given', (select count(*) from public.vw_user_badges),
    'listings', (select count(*) from public.vw_market),
    'trades', (select count(*) from public.vw_trades),
    'shares', (select count(*) from public.vw_shares));
end;
$$;

-- ------------------------------------------------ the functions that were there
do $do$
declare
  f record;
  src text;
  was text;
  note text;
begin
  for f in select p.oid, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prokind = 'f' and p.proname in ('vw_admin_set_username', 'vw_admin_set_password', 'vw_admin_set_admin', 'vw_admin_set_wallet', 'vw_admin_give_badge',
      'vw_admin_save_code', 'vw_admin_delete_code', 'vw_admin_save_badge', 'vw_admin_delete_badge', 'vw_admin_set_setting', 'vw_admin_cast_save', 'vw_admin_cast_delete', 'vw_admin_people', 'vw_share_build2')
  loop
    was := pg_get_functiondef(f.oid);
    src := was;
    -- What admins do is written down.
    note := case f.proname
      when 'vw_admin_set_username' then '''Username of @'' || public.vw_uname(target) || '' is now @'' || lower(trim(uname))'
      when 'vw_admin_set_password' then '''New password for @'' || public.vw_uname(target)'
      when 'vw_admin_set_admin' then 'case when on_ then ''Made @'' || public.vw_uname(target) || '' an admin'' else ''Removed @'' || public.vw_uname(target) || '' as admin'' end'
      when 'vw_admin_set_wallet' then '''Set @'' || public.vw_uname(target) || '' to level '' || l || '' with '' || c || '' WishCoins'''
      when 'vw_admin_give_badge' then 'case when on_ then ''Gave @'' else ''Took back from @'' end || public.vw_uname(target) || '' the badge '' || badge'
      when 'vw_admin_save_code' then '''Saved the gift code '' || upper(c->>''code'')'
      when 'vw_admin_delete_code' then '''Deleted the gift code '' || upper(k)'
      when 'vw_admin_save_badge' then '''Saved the badge '' || coalesce(b->>''name'', '''')'
      when 'vw_admin_delete_badge' then '''Deleted the badge '' || badge'
      when 'vw_admin_set_setting' then '''Changed the app setting '' || k'
      when 'vw_admin_cast_save' then '''Sent a drop: '' || left(coalesce(c->>''title'', ''''), 80)'
      when 'vw_admin_cast_delete' then '''Deleted a drop''' end;
    if note is not null and src !~ 'vw_admin_note' then
      src := replace(src, 'perform public.vw_admin_check();', E'perform public.vw_admin_check();\n  perform public.vw_admin_note(' || note || ');');
    end if;
    -- A new name waiting isn't thrown away with an older level.
    if f.proname = 'vw_admin_set_wallet' then src := replace(src, '@admin:set %', '@admin:set coins=%'); end if;
    if f.proname = 'vw_admin_people' and src !~ 'banned_until' then
      src := replace(src, 'u.created_at, u.last_sign_in_at, v.data,', 'u.created_at, u.last_sign_in_at, case when u.banned_until > now() then u.banned_until end as banned, v.data,');
      src := replace(src, 'when ''new'' then', 'when ''banned'' then banned is not null when ''new'' then');
      src := replace(src, '''name'', p.data->>''name'',', '''name'', p.data->>''name'', ''banned'', p.banned,');
    end if;
    -- Profiles: the accessories an account owns (8 letters each) and today's checkpoints.
    if f.proname = 'vw_share_build2' and src !~ 'extras' then
      src := replace(src, E'      ''value'', case when', E'      ''extras'', case when jsonb_typeof(live->''extras'') = ''object'' then jsonb_strip_nulls(jsonb_build_object(
                 ''sprays'', case when public.vw_on(sec, ''sprays'', allm) then live->''extras''->''sprays'' end,
                 ''playercards'', case when public.vw_on(sec, ''cards'', allm) then live->''extras''->''playercards'' end,
                 ''buddies'', case when public.vw_on(sec, ''buddies'', allm) then live->''extras''->''buddies'' end,
                 ''flex'', case when public.vw_on(sec, ''flex'', allm) then live->''extras''->''flex'' end,
                 ''agents'', case when public.vw_on(sec, ''agents'', allm) then live->''extras''->''agents'' end,
                 ''playertitles'', case when public.vw_on(sec, ''titles'', allm) then live->''extras''->''playertitles'' end)) end,
      ''checkpoints'', case when public.vw_on(sec, ''missions'', allm) then live->''checkpoints'' end,
      ''value'', case when');
    end if;
    if src <> was then execute src; end if;
  end loop;
end;
$do$;

do $do$
declare f text;
begin
  foreach f in array array['vw_admin_logs()', 'vw_admin_set_save(jsonb)', 'vw_admin_set_more(bigint, integer)', 'vw_admin_sets()', 'vw_admin_set_codes(bigint)', 'vw_admin_set_delete(bigint)',
    'vw_admin_codes()', 'vw_redeem(text)', 'vw_admin_set_name(uuid, text)', 'vw_admin_suspend(uuid, integer)', 'vw_admin_sign_out(uuid)', 'vw_admin_feed()', 'vw_admin_coins()',
    'vw_admin_listings(text, text, integer, integer)', 'vw_admin_unlist(uuid, text)', 'vw_admin_stats()'] loop
    execute 'revoke all on function public.' || f || ' from public, anon';
    execute 'grant execute on function public.' || f || ' to authenticated';
  end loop;
end;
$do$;

select 'ok' as v42,
  (select count(*) from pg_proc where proname like 'vw_admin%' and prosrc like '%vw_admin_note%') as written_down,
  (select prosrc like '%extras%' from pg_proc where proname = 'vw_share_build2') as profiles,
  (select prosrc like '%banned_until%' from pg_proc where proname = 'vw_admin_people') as people,
  has_table_privilege(current_user, 'auth.sessions', 'delete') as sessions, has_table_privilege(current_user, 'auth.users', 'update') as users;
