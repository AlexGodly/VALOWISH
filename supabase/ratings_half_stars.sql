-- Half-star ratings (website v56 / app 3.6.0): 0.5 to 5 in steps of 0.5.
drop view if exists public.rating_summary;
alter table public.ratings drop constraint if exists ratings_stars_check;
alter table public.ratings alter column stars type numeric(2,1) using stars::numeric;
alter table public.ratings add constraint ratings_stars_check check (stars >= 0.5 and stars <= 5 and stars * 2 = floor(stars * 2));
create or replace view public.rating_summary with (security_invoker = true) as
  select item_id, round(avg(stars)::numeric, 2) as average, count(*)::int as count
  from public.ratings group by item_id;
grant select on public.rating_summary to anon, authenticated;
