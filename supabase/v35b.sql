-- VALOWISH 35.0: lets the phone's background service ask "anything new?" while
-- the app is closed, with a key that can only answer that (not your login).
create table if not exists public.vw_peek_keys (
  user_id uuid primary key references auth.users(id) on delete cascade,
  key text not null unique default replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '')
);
alter table public.vw_peek_keys enable row level security;
revoke all on public.vw_peek_keys from anon, authenticated;

create or replace function public.vw_peek_key()
returns text language plpgsql security definer set search_path = '' as $$
declare k text;
begin
  if auth.uid() is null then return null; end if;
  insert into public.vw_peek_keys (user_id) values (auth.uid()) on conflict (user_id) do nothing;
  select key into k from public.vw_peek_keys where user_id = auth.uid();
  return k;
end;
$$;
revoke all on function public.vw_peek_key() from public, anon;
grant execute on function public.vw_peek_key() to authenticated;

create or replace function public.vw_peek(k text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'inbox', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 't', coalesce(i.info->>'t', ''), 'from', i.info->>'from', 'note', i.note, 'coins', i.coins, 'title', i.info->>'title', 'at', i.created_at) order by i.id desc), '[]'::jsonb)
              from (select * from public.vw_inbox where user_id = p.user_id and note not like '@admin:%' order by id desc limit 10) i),
    'trades', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'from', public.vw_uname(t.from_user))), '[]'::jsonb)
               from (select * from public.vw_trades where to_user = p.user_id order by created_at desc limit 10) t),
    'casts', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'title', c.title, 'body', left(c.body, 120))), '[]'::jsonb)
              from (select * from public.vw_casts x where x.created_at > now() - interval '3 days' and public.vw_cast_for(x.audience, p.user_id) order by x.id desc limit 5) c))
  from public.vw_peek_keys p where char_length(k) = 64 and p.key = k;
$$;
revoke all on function public.vw_peek(text) from public;
grant execute on function public.vw_peek(text) to anon, authenticated;
select 'ok' as v35b;
