-- VALOWISH 46.0: Agent Ranking. One small row for each player who shares a
-- ranking: agent id -> -10 to 10. Everyone reads only the averages.
create table if not exists public.agent_tiers (
  user_id uuid primary key references auth.users(id) on delete cascade,
  v jsonb not null,
  at timestamptz not null default now()
);
alter table public.agent_tiers enable row level security;
revoke all on public.agent_tiers from anon, authenticated;

create or replace function public.vw_agent_tiers_save(v jsonb)
 returns void
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare clean jsonb;
begin
  if auth.uid() is null then raise exception 'Log in first'; end if;
  if jsonb_typeof(v) <> 'object' then raise exception 'Not a ranking'; end if;
  -- Only agent ids with whole numbers from -10 to 10, 60 at most.
  select jsonb_object_agg(k, n) into clean from (
    select e.key as k, greatest(-10, least(10, round((e.value #>> '{}')::numeric)))::int as n
    from jsonb_each(v) e
    where e.key ~ '^[0-9a-f-]{36}$' and jsonb_typeof(e.value) = 'number'
    order by e.key limit 60) x;
  if clean is null then raise exception 'Not a ranking'; end if;
  insert into public.agent_tiers as t (user_id, v, at) values (auth.uid(), clean, now())
  on conflict (user_id) do update set v = excluded.v, at = now();
end $function$;
revoke all on function public.vw_agent_tiers_save(jsonb) from public, anon;
grant execute on function public.vw_agent_tiers_save(jsonb) to authenticated;

create or replace function public.vw_agent_tiers()
 returns jsonb
 language sql
 stable security definer
 set search_path to ''
as $function$
  select jsonb_build_object(
    'n', (select count(*) from public.agent_tiers),
    'avg', coalesce((select jsonb_object_agg(k, a) from (
      select e.key as k, round(avg((e.value #>> '{}')::numeric), 1) as a
      from (select v from public.agent_tiers order by at desc limit 2000) t, jsonb_each(t.v) e
      group by e.key) x), '{}'::jsonb));
$function$;
revoke all on function public.vw_agent_tiers() from public;
grant execute on function public.vw_agent_tiers() to anon, authenticated;
