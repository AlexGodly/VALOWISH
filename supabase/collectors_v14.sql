-- Collectors (website v78 / app 14.1).
-- vw_top_scores gains columns, so it is dropped and made again.
drop function if exists public.vw_top_scores(text);
-- (rest) Leaderboards show each player's picture
-- and badges. Anyone can look up a VALOWISH user's WishCoins, level and card
-- collection unless they hid it (cardBook.private). Read live, nothing copied.

create or replace function public.vw_top_scores(game text)
returns table (username text, best integer, pfp text, badges jsonb) language sql stable security definer set search_path = '' as $$
  select split_part(u.email, '@', 1), g.best, public.vw_pfp(v.data), public.vw_badges(u.id)
  from public.vw_game_scores g join auth.users u on u.id = g.user_id
  left join public.valowish_data v on v.user_id = g.user_id
  where g.game = vw_top_scores.game
  order by g.best desc, g.updated_at asc
  limit 20;
$$;
revoke all on function public.vw_top_scores(text) from public;
grant execute on function public.vw_top_scores(text) to anon, authenticated;

create or replace function public.vw_collector_card(u_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_strip_nulls(jsonb_build_object(
    'username', split_part(u.email, '@', 1),
    'pfp', public.vw_pfp(v.data),
    'badges', public.vw_badges(u.id),
    'xp', coalesce((v.data->'minigames'->>'xp')::int, 0),
    'coins', coalesce((v.data->'minigames'->>'coins')::int, 0),
    'unique', (select count(*) from jsonb_each(case when jsonb_typeof(v.data->'cardBook'->'cards') = 'object' then v.data->'cardBook'->'cards' else '{}'::jsonb end) c where (c.value)::text ~ '^[0-9]+$' and (c.value)::int > 0)))
  from auth.users u join public.valowish_data v on v.user_id = u.id
  where u.id = u_id;
$$;
revoke all on function public.vw_collector_card(uuid) from public, anon, authenticated;

create or replace function public.vw_collector_search(q text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(public.vw_collector_card(u.id) order by split_part(u.email, '@', 1)), '[]'::jsonb)
  from (select u.id, u.email from public.valowish_data v join auth.users u on u.id = v.user_id
        where q is not null and char_length(trim(q)) >= 2 and char_length(q) <= 40
          and u.email like '%@users.valowish.app'
          and split_part(u.email, '@', 1) like '%' || replace(replace(lower(trim(q)), '%', ''), '_', '\_') || '%'
          and (v.data ? 'minigames' or v.data ? 'cardBook')
          and not coalesce((v.data->'cardBook'->>'private')::boolean, false)
        limit 20) u;
$$;
revoke all on function public.vw_collector_search(text) from public;
grant execute on function public.vw_collector_search(text) to anon, authenticated;

create or replace function public.vw_collector(uname text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select public.vw_collector_card(u.id) || jsonb_strip_nulls(jsonb_build_object(
    'joined', u.created_at,
    'earned', coalesce((v.data->'minigames'->>'earned')::int, 0),
    'packs', coalesce((v.data->'cardBook'->>'packs')::int, 0),
    'checkIn', v.data->'cardBook'->'checkIn',
    'games', v.data->'minigames'->'games',
    'cards', case when jsonb_typeof(v.data->'cardBook'->'cards') = 'object' then v.data->'cardBook'->'cards' else '{}'::jsonb end,
    'recent', v.data->'cardBook'->'recent'))
  from auth.users u join public.valowish_data v on v.user_id = u.id
  where uname is not null and u.email = lower(trim(uname)) || '@users.valowish.app'
    and not coalesce((v.data->'cardBook'->>'private')::boolean, false);
$$;
revoke all on function public.vw_collector(text) from public;
grant execute on function public.vw_collector(text) to anon, authenticated;
