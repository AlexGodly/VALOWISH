-- Minigames leaderboards (website v76 / app 14.0). One row per user and game
-- with the best score: tiny, and only written when a run beats it.
create table if not exists public.vw_game_scores (
  user_id uuid not null references auth.users(id) on delete cascade,
  game text not null check (char_length(game) between 2 and 24),
  best integer not null check (best between 0 and 100000),
  updated_at timestamptz not null default now(),
  primary key (user_id, game)
);
alter table public.vw_game_scores enable row level security;
revoke all on public.vw_game_scores from anon, authenticated;

create or replace function public.vw_submit_score(game text, score integer)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null or vw_submit_score.score is null or vw_submit_score.score <= 0 or vw_submit_score.score > 100000
     or char_length(vw_submit_score.game) not between 2 and 24 then return; end if;
  insert into public.vw_game_scores as g (user_id, game, best) values (auth.uid(), vw_submit_score.game, vw_submit_score.score)
  on conflict on constraint vw_game_scores_pkey do update set best = excluded.best, updated_at = now() where g.best < excluded.best;
end;
$$;
revoke all on function public.vw_submit_score(text, integer) from public, anon;
grant execute on function public.vw_submit_score(text, integer) to authenticated;

create or replace function public.vw_top_scores(game text)
returns table (username text, best integer) language sql stable security definer set search_path = '' as $$
  select split_part(u.email, '@', 1), g.best
  from public.vw_game_scores g join auth.users u on u.id = g.user_id
  where g.game = vw_top_scores.game
  order by g.best desc, g.updated_at asc
  limit 20;
$$;
revoke all on function public.vw_top_scores(text) from public;
grant execute on function public.vw_top_scores(text) to anon, authenticated;
