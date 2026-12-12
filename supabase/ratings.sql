-- Community ratings (website v41 / app 1.8.4): 1-5 stars and a short review
-- per item and VALOWISH account. Everyone can read; you can only write your own.
create table if not exists public.ratings (
  item_id text not null check (char_length(item_id) between 1 and 120),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  stars smallint not null check (stars between 1 and 5),
  review text not null default '' check (char_length(review) <= 280),
  author text not null default '' check (char_length(author) <= 40),
  updated_at timestamptz not null default now(),
  primary key (item_id, user_id)
);
alter table public.ratings enable row level security;
drop policy if exists "ratings readable by all" on public.ratings;
create policy "ratings readable by all" on public.ratings for select to anon, authenticated using (true);
drop policy if exists "rate as yourself" on public.ratings;
create policy "rate as yourself" on public.ratings for insert to authenticated with check (user_id = auth.uid());
drop policy if exists "edit your rating" on public.ratings;
create policy "edit your rating" on public.ratings for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists "remove your rating" on public.ratings;
create policy "remove your rating" on public.ratings for delete to authenticated using (user_id = auth.uid());
create index if not exists ratings_item_idx on public.ratings (item_id, updated_at desc);
create or replace view public.rating_summary with (security_invoker = true) as
  select item_id, round(avg(stars)::numeric, 2) as average, count(*)::int as count
  from public.ratings group by item_id;
grant select on public.rating_summary to anon, authenticated;
grant select on public.ratings to anon;
grant select, insert, update, delete on public.ratings to authenticated;
