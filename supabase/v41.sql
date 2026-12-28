-- VALOWISH 41.0. No new table, nothing copied, no row changed.
-- A profile whose owner never chose is on and can be found by its username. Whoever
-- turned their profile off, hid a part or hid an account keeps that choice.

create or replace function public.vw_share_on(d jsonb)
returns boolean language sql immutable as $$
  select coalesce((d->'share'->>'on')::boolean, true);
$$;
create or replace function public.vw_share_named(d jsonb)
returns boolean language sql immutable as $$
  select coalesce((d->'share'->>'byName')::boolean, (d->'share'->>'on') is null);
$$;
revoke all on function public.vw_share_on(jsonb) from public, anon, authenticated;
revoke all on function public.vw_share_named(jsonb) from public, anon, authenticated;

-- The same two questions, asked in one place by everything that shows a profile.
do $do$
declare
  f record;
  src text;
  was text;
begin
  for f in select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prokind = 'f' and p.proname in ('shared_profile_for_riot', 'search_valowish_users', 'shared_profile', 'vw_user_card',
      'vw_collector_riots', 'vw_person', 'vw_share_build2', 'vw_riot_owner', 'vw_profile', 'vw_riot_people')
  loop
    was := pg_get_functiondef(f.oid);
    src := regexp_replace(was, 'coalesce\(\((v|d)\.data->''share''->>''on''\)::boolean, false\)', 'public.vw_share_on(\1.data)', 'g');
    src := regexp_replace(src, 'coalesce\(\((v|d)\.data->''share''->>''byName''\)::boolean, false\)', 'public.vw_share_named(\1.data)', 'g');
    src := replace(src, 'coalesce((s->>''on'')::boolean, allm)', 'coalesce((s->>''on'')::boolean, true)');
    src := replace(src, 'coalesce((s->>''byName'')::boolean, false)', 'coalesce((s->>''byName'')::boolean, (s->>''on'') is null)');
    -- Never chose: everything shows but the wallet and purchases, until they open the
    -- app and see what their profile shows.
    if src !~ 'never chose' then
      src := replace(src, E'  allm := allm or own;\n', E'  allm := allm or own;\n  -- never chose\n  if not allm and (d.data->''share''->>''on'') is null then\n    allm := true;\n    sec := ''{"wallet": false, "purchases": false}''::jsonb || sec;\n  end if;\n');
    end if;
    if src <> was then execute src; end if;
  end loop;
end;
$do$;

select 'ok' as v41, count(*) as profiles, count(*) filter (where v.data->'share'->>'on' is null) as never_chose,
  count(*) filter (where v.data->'share'->>'on' = 'false') as turned_off
from public.valowish_data v;
