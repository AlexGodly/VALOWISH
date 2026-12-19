-- Community bundle book (website v56 / app 3.6.0): every featured bundle a
-- signed-in player's store showed, with Riot's real contents and prices.
create table if not exists public.bundles_seen (
  id text primary key check (char_length(id) between 1 and 80),
  data jsonb not null check (pg_column_size(data) < 20000),
  updated_at timestamptz not null default now()
);
alter table public.bundles_seen enable row level security;
drop policy if exists "bundles readable by all" on public.bundles_seen;
create policy "bundles readable by all" on public.bundles_seen for select to anon, authenticated using (true);
drop policy if exists "signed-in players add bundles" on public.bundles_seen;
create policy "signed-in players add bundles" on public.bundles_seen for insert to authenticated with check (true);
drop policy if exists "signed-in players update bundles" on public.bundles_seen;
create policy "signed-in players update bundles" on public.bundles_seen for update to authenticated using (true) with check (true);
grant select on public.bundles_seen to anon, authenticated;
grant insert, update on public.bundles_seen to authenticated;
