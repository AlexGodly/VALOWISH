-- VALOWISH v38: change a username without Supabase emailing the old address.
-- Run once in Supabase → SQL Editor.
create or replace function public.change_username(new_username text)
returns text language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  u text := lower(trim(new_username));
  new_email text;
  old_email text;
  meta jsonb;
begin
  if uid is null then return 'not_signed_in'; end if;
  if u !~ '^[a-z0-9_.]{3,20}$' then return 'invalid'; end if;
  new_email := u || '@users.valowish.app';
  select email, coalesce(raw_user_meta_data, '{}'::jsonb) into old_email, meta from auth.users where id = uid;
  if old_email = new_email then return 'ok'; end if;
  if exists (select 1 from auth.users where lower(email) = new_email and id <> uid) then return 'taken'; end if;
  meta := meta || jsonb_build_object('username', u);
  if old_email is not null and old_email not like '%@users.valowish.app' and coalesce(meta->>'contact_email', '') = '' then
    meta := meta || jsonb_build_object('contact_email', old_email);
  end if;
  update auth.users set email = new_email, raw_user_meta_data = meta, email_confirmed_at = coalesce(email_confirmed_at, now()), updated_at = now() where id = uid;
  update auth.identities set identity_data = coalesce(identity_data, '{}'::jsonb) || jsonb_build_object('email', new_email), updated_at = now() where user_id = uid and provider = 'email';
  return 'ok';
end;
$$;
revoke all on function public.change_username(text) from public, anon;
grant execute on function public.change_username(text) to authenticated;
