-- VALOWISH 27.7: every badge is a regular badge (Owner and OG are no longer
-- built in), with a full style: icon, colours, gradient, border, glow and
-- animation. Nothing is copied.
alter table public.vw_badge_defs add column if not exists style jsonb not null default '{}'::jsonb;
do $$ begin
  alter table public.vw_badge_defs add constraint vw_badge_style_size check (octet_length(style::text) <= 2000);
exception when duplicate_object then null; end $$;

insert into public.vw_badge_defs (id, name, label, icon, color, description, style) values
  ('owner', 'Owner', '', '', '#F0B232', 'Made VALOWISH',
   '{"icon":"workspace_premium","iconColor":"#3A2600","textColor":"#2B1C00","bg":["#B8860B","#FFF4C2","#D4A017","#8C6200"],"border":"#FFE8A3","glow":"#F0B232","anim":"shine"}'::jsonb),
  ('og', 'OG', '', '', '#6C4BD8', 'One of the first VALOWISH users',
   '{"icon":"auto_awesome","iconColor":"#FFFFFF","textColor":"#FFFFFF","bg":["#0E6E66","#6C4BD8"],"border":"#9EF0E1","anim":"none"}'::jsonb)
on conflict (id) do nothing;

-- The people who had them built in keep them, as ordinary badges.
insert into public.vw_user_badges (user_id, badge)
  select u.id, x.b from auth.users u
  join (values ('alexgodly', 'owner'), ('piesda', 'og'), ('pkingsnr', 'og')) as x(n, b) on lower(u.email) = x.n || '@users.valowish.app'
on conflict do nothing;

create or replace function public.vw_badge_list()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'label', label, 'icon', icon, 'color', color, 'description', description, 'style', style) order by created_at), '[]'::jsonb)
  from public.vw_badge_defs;
$$;
revoke all on function public.vw_badge_list() from public;
grant execute on function public.vw_badge_list() to anon, authenticated;

-- A user's badges: the one they chose to show first, then the rest.
create or replace function public.vw_badges(uid uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  with b as (select ub.badge as b, ub.given_at from public.vw_user_badges ub where ub.user_id = uid),
  pick as (select nullif(v.data->>'badge', '') as p from public.valowish_data v where v.user_id = uid)
  select coalesce(jsonb_agg(b.b order by (b.b = (select p from pick)) desc nulls last, b.given_at, b.b), '[]'::jsonb) from b;
$$;
revoke all on function public.vw_badges(uuid) from public, anon, authenticated;

create or replace function public.vw_admin_save_badge(b jsonb)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  perform public.vw_admin_check();
  insert into public.vw_badge_defs (id, name, label, icon, color, description, style)
  values (lower(b->>'id'), b->>'name', coalesce(b->>'label', ''), coalesce(b->>'icon', ''), coalesce(b->>'color', '#FF4655'), coalesce(b->>'description', ''),
          case when jsonb_typeof(b->'style') = 'object' then b->'style' else '{}'::jsonb end)
  on conflict (id) do update set name = excluded.name, label = excluded.label, icon = excluded.icon, color = excluded.color, description = excluded.description, style = excluded.style;
  return true;
end;
$$;
revoke all on function public.vw_admin_save_badge(jsonb) from public, anon;
grant execute on function public.vw_admin_save_badge(jsonb) to authenticated;
