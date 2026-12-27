-- VALOWISH 34.0. No new tables, nothing copied.
-- 1) Gifts can hold tokens, keys and tickets. They travel in the delivery's
--    note, right after the sender's name, where a message can't imitate them.
create or replace function public.vw_gift2(to_name text, coins integer, cards jsonb, note text default '', tokens jsonb default '{}'::jsonb)
returns boolean language plpgsql security definer set search_path = '' as $$
declare t uuid; k text; n integer; list text := '';
begin
  if auth.uid() is null then raise exception 'Log in to send gifts'; end if;
  select id into t from auth.users where email = lower(trim(to_name)) || '@users.valowish.app';
  if t is null or t = auth.uid() then raise exception 'That collector wasn''t found'; end if;
  if coalesce(jsonb_typeof(tokens), '') <> 'object' then raise exception 'That gift isn''t valid'; end if;
  foreach k in array array['luck', 'pirate', 'rare', 'free', 'keys', 'tickets'] loop
    if tokens ? k then
      if coalesce(tokens->>k, '') !~ '^[0-9]{1,3}$' then raise exception 'Up to 999 of each token at once'; end if;
      n := (tokens->>k)::integer;
      if n > 0 then list := list || case when list = '' then '' else ',' end || k || ':' || n; end if;
    end if;
  end loop;
  if coins < 0 or coins > 100000000 or not public.vw_cardlist(cards) or (coins = 0 and jsonb_array_length(cards) = 0 and list = '') then
    raise exception 'Send WishCoins, tokens or up to 50 cards';
  end if;
  if (select count(*) from public.vw_inbox where user_id = t) >= 500 then raise exception '@% has too many deliveries waiting; try later', to_name; end if;
  insert into public.vw_inbox (user_id, coins, cards, note)
  values (t, coins, cards, left('Gift from @' || public.vw_uname(auth.uid()) || case when list = '' then '' else ' [tokens ' || list || ']' end
    || case when coalesce(note, '') = '' then '' else ': ' || left(note, 60) end, 120));
  return true;
end;
$$;
revoke all on function public.vw_gift2(text, integer, jsonb, text, jsonb) from public, anon;
grant execute on function public.vw_gift2(text, integer, jsonb, text, jsonb) to authenticated;

-- 2) The Riot accounts on a collector's profile: only the ones their owner
--    already shows on their shared VALOWISH page.
create or replace function public.vw_collector_riots(uname text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('puuid', r.key, 'riotId', r.value->>'riotId', 'region', r.value->>'region') order by r.value->>'riotId'), '[]'::jsonb)
  from auth.users u
  join public.valowish_data v on v.user_id = u.id
  cross join lateral jsonb_each(case when jsonb_typeof(v.data->'riotProfiles') = 'object' then v.data->'riotProfiles' else '{}'::jsonb end) r
  where uname is not null and u.email = lower(trim(uname)) || '@users.valowish.app'
    and coalesce((v.data->'share'->>'on')::boolean, false)
    and coalesce((v.data->'share'->'sections'->>'riotId')::boolean, true)
    and coalesce((v.data->'share'->'accounts'->>r.key)::boolean, true)
    and not coalesce((public.vw_cb(v.data)->>'private')::boolean, false);
$$;
revoke all on function public.vw_collector_riots(text) from public;
grant execute on function public.vw_collector_riots(text) to anon, authenticated;
