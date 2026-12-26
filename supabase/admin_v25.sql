-- VALOWISH 25: admins can search who redeemed a gift code and take a
-- redemption back, so that account can redeem the code again.
-- No new tables: one small timestamp column on vw_code_uses.

alter table public.vw_code_uses add column if not exists at timestamptz not null default now();

-- Who redeemed a code, newest first, filtered by username.
create or replace function public.vw_admin_code_users(k text, q text default '')
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  return (select coalesce(jsonb_agg(jsonb_build_object('u', split_part(u.email, '@', 1), 'at', c.at) order by c.at desc), '[]'::jsonb)
          from public.vw_code_uses c join auth.users u on u.id = c.user_id
          where c.code = upper(k)
            and (coalesce(q, '') = '' or split_part(u.email, '@', 1) like '%' || lower(trim(q)) || '%'));
end;
$$;
revoke all on function public.vw_admin_code_users(text, text) from public, anon;
grant execute on function public.vw_admin_code_users(text, text) to authenticated;

-- Take a redemption back: the account can redeem the code again and the
-- code gets its use back. What they already received stays theirs.
create or replace function public.vw_admin_remove_code_use(k text, uname text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  uid uuid;
begin
  perform public.vw_admin_check();
  select u.id into uid from auth.users u where u.email = lower(trim(uname)) || '@users.valowish.app';
  if uid is null then raise exception 'No account called @%', uname; end if;
  delete from public.vw_code_uses c where c.code = upper(k) and c.user_id = uid;
  if not found then raise exception '@% hasn''t redeemed %', uname, upper(k); end if;
  update public.vw_codes set uses = greatest(uses - 1, 0) where code = upper(k);
end;
$$;
revoke all on function public.vw_admin_remove_code_use(text, text) from public, anon;
grant execute on function public.vw_admin_remove_code_use(text, text) to authenticated;
