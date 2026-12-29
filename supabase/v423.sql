-- VALOWISH 42.1: old lists from before Riot accounts, deleted by their owner
-- (listsGone) and brought back by an older device, stopped every device of that
-- account from syncing. They go again, with a copy kept for safety.
create table if not exists public.vw_old_lists (user_id uuid primary key references auth.users(id) on delete cascade, lists jsonb not null, at timestamptz not null default now());
alter table public.vw_old_lists enable row level security;
revoke all on public.vw_old_lists from public, anon, authenticated;

with keys(k) as (select unnest(array['wishlist', 'owned', 'priority', 'favorites', 'loadouts', 'buyingPlans', 'goals'])),
stuck as (
  select v.user_id, (select jsonb_object_agg(k, v.data->k) from keys where jsonb_typeof(v.data->k) = 'array' and v.data->k <> '[]'::jsonb) as lists
  from public.valowish_data v
  where jsonb_typeof(v.data->'listsGone') = 'string' and jsonb_typeof(v.data->'riotProfiles') = 'object' and v.data->'riotProfiles' <> '{}'::jsonb
), kept as (
  insert into public.vw_old_lists (user_id, lists) select user_id, lists from stuck where lists is not null
  on conflict (user_id) do nothing returning user_id
)
update public.valowish_data v
set data = v.data || (select jsonb_object_agg(k, '[]'::jsonb) from keys), updated_at = now()
where v.user_id in (select user_id from kept);

select 'ok' as v423, (select string_agg(split_part(u.email, '@', 1) || ' kept ' || (select sum(jsonb_array_length(e.value)) from jsonb_each(o.lists) e), ', ') from public.vw_old_lists o join auth.users u on u.id = o.user_id) as kept,
  (select string_agg(split_part(u.email, '@', 1) || ' root ' || jsonb_array_length(v.data->'wishlist') || ' accounts ' || (select sum(jsonb_array_length(coalesce(p.value->'data'->'wishlist', '[]'::jsonb))) from jsonb_each(v.data->'riotProfiles') p), ', ')
   from public.valowish_data v join auth.users u on u.id = v.user_id where v.user_id in (select user_id from public.vw_old_lists)) as now_;
