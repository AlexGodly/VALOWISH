-- VALOWISH 42.1: Vault worth is worked out live from what everyone owns and
-- Riot's own prices, so it needs nothing from anyone's app.
create or replace function public.vw_val_score(d jsonb, board text)
returns integer language sql stable security definer set search_path = '' as $$
  select case
    when coalesce(d->'share'->>'on', '') = 'false' then null
    when board = 'rank' and coalesce(d->'share'->'sections'->>'rank', '') <> 'false' then (
      select max((r->>'tier')::numeric::int * 10000 + least(9999, greatest(0, coalesce((r->>'rr')::numeric::int, 0))))
      from jsonb_each(case when jsonb_typeof(d->'riotLive') = 'object' then d->'riotLive' else '{}'::jsonb end) e
      cross join lateral (select e.value->'stats'->'rank' as r) x
      where jsonb_typeof(r->'tier') = 'number' and (r->>'tier')::numeric between 3 and 30
        and coalesce(d->'share'->'accounts'->>e.key, '') <> 'false'
        and coalesce(d->'share'->'accSections'->e.key->>'rank', '') <> 'false')
    when board = 'worth' and coalesce(d->'share'->'sections'->>'value', '') <> 'false' and coalesce(d->'share'->'sections'->>'skins', '') <> 'false' then
      least(20000000, greatest(case when jsonb_typeof(d->'worth') = 'number' then (d->>'worth')::numeric else 0 end, coalesce((
        select sum((p.prices->>o.id)::numeric)
        from jsonb_each(case when jsonb_typeof(d->'riotProfiles') = 'object' then d->'riotProfiles' else '{}'::jsonb end) e
        cross join lateral jsonb_array_elements_text(case when jsonb_typeof(e.value->'data'->'owned') = 'array' then e.value->'data'->'owned' else '[]'::jsonb end) o(id)
        cross join (select s.data->'prices' as prices from public.store_offers s where s.id = 'riot') p
        where position(':' in o.id) = 0 and jsonb_typeof(p.prices->o.id) = 'number'
          and coalesce(d->'share'->'accounts'->>e.key, '') <> 'false'
          and coalesce(d->'share'->'accSections'->e.key->>'value', '') <> 'false'
          and coalesce(d->'share'->'accSections'->e.key->>'skins', '') <> 'false'), 0)))::int
  end;
$$;
revoke all on function public.vw_val_score(jsonb, text) from public, anon, authenticated;

select 'ok' as v421, (select count(*) from public.vw_top_stat('worth')) as worth_board, (select count(*) from public.vw_top_stat('rank')) as rank_board,
  (select string_agg(username || ' ' || best, ', ') from public.vw_top_stat('worth')) as worth;
