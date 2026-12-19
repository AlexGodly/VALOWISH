-- Riot's offer list (website v57 / app 3.7.0): every skin the daily store can
-- sell, with its VP price, as a signed-in player's app last read it. The same
-- for every account, so everyone gets real prices and limited-edition labels.
create table if not exists public.store_offers (
  id text primary key check (id in ('riot')),
  data jsonb not null check (pg_column_size(data) < 400000),
  updated_at timestamptz not null default now()
);
alter table public.store_offers enable row level security;
drop policy if exists "offers readable by all" on public.store_offers;
create policy "offers readable by all" on public.store_offers for select to anon, authenticated using (true);
drop policy if exists "signed-in players add offers" on public.store_offers;
create policy "signed-in players add offers" on public.store_offers for insert to authenticated with check (true);
drop policy if exists "signed-in players update offers" on public.store_offers;
create policy "signed-in players update offers" on public.store_offers for update to authenticated using (true) with check (true);
grant select on public.store_offers to anon, authenticated;
grant insert, update on public.store_offers to authenticated;
