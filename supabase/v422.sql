-- VALOWISH 42.1: sell as many cards as you want, and profiles say which stats
-- someone hides, so every other account always shows the same ones.
create or replace function public.vw_market_cap_of(u uuid)
returns integer language sql stable security definer set search_path = '' as $$
  select 1000000;
$$;
revoke all on function public.vw_market_cap_of(uuid) from public, anon, authenticated;

-- An older app can't charge for more room anymore.
create or replace function public.vw_market_add_slots()
returns integer language plpgsql security definer set search_path = '' as $$
begin
  raise exception 'You don''t need slots anymore: sell as many cards as you want';
end;
$$;
revoke all on function public.vw_market_add_slots() from public, anon;
grant execute on function public.vw_market_add_slots() to authenticated;

do $do$
declare f text := pg_get_functiondef('public.vw_share_build2(uuid,jsonb,timestamptz,text,boolean)'::regprocedure);
  was text := $q$'noMatches', case when not public.vw_on(sec, 'matches', allm) then true end,$q$;
begin
  if position('''hides''' in f) > 0 then return; end if;
  if position(was in f) = 0 then raise exception 'vw_share_build2 is not the version this expects'; end if;
  if position('''rrHistory'', case' in f) = 0 then raise exception 'vw_share_build2 is not the version this expects'; end if;
  f := replace(f, '''rrHistory'', case', '''noGames'', case when public.vw_on(sec, ''combat'', allm) then live->''stats''->''noGames'' end, ''rrHistory'', case');
  execute replace(f, was, was || $q$
      'hides', (select jsonb_agg(h.x) from unnest(array['rank', 'ranked', 'combat']) h(x) where not public.vw_on(sec, h.x, allm)),$q$);
end;
$do$;

select 'ok' as v422, public.vw_market_cap_of(null) as cap,
  position('''hides''' in pg_get_functiondef('public.vw_share_build2(uuid,jsonb,timestamptz,text,boolean)'::regprocedure)) > 0 as hides,
  has_function_privilege('anon', 'public.vw_share_build2(uuid,jsonb,timestamptz,text,boolean)', 'execute') as open_to_anon;
