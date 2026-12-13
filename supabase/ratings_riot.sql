-- Ratings v50 / app 3.2.0: one vote per VALOWISH account (primary key) and
-- one per Riot account. riot_key is an anonymous hash of the Riot account,
-- never the account id itself.
alter table public.ratings add column if not exists riot_key text
  check (riot_key is null or char_length(riot_key) between 16 and 80);
create unique index if not exists ratings_item_riot_uq on public.ratings (item_id, riot_key) where riot_key is not null;
create index if not exists ratings_user_idx on public.ratings (user_id);
