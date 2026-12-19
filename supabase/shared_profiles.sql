-- Public profile links (website v58 / app 4.0.0). No copied table: the link
-- reads your own synced row, and only data->'share'->'public' (the sections
-- you switched on) is ever returned, and only while sharing is on.
create index if not exists valowish_data_share_idx on public.valowish_data ((data->'share'->>'id'));
create or replace function public.shared_profile(share_id text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('profile', d.data->'share'->'public', 'updated_at', d.updated_at)
  from public.valowish_data d
  where char_length(share_id) between 8 and 40
    and d.data->'share'->>'id' = share_id
    and coalesce((d.data->'share'->>'on')::boolean, false)
  limit 1;
$$;
revoke all on function public.shared_profile(text) from public;
grant execute on function public.shared_profile(text) to anon, authenticated;
